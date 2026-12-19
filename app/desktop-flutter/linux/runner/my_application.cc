#include "my_application.h"

#include <flutter_linux/flutter_linux.h>
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

#include "flutter/generated_plugin_registrant.h"
#include "subtitle_x11_overlay.h"
#include "vlc_x11_sink.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

static GtkWidget* g_vlc_sink = nullptr;
static GtkWidget* g_sub_overlay = nullptr;
static FlView* g_fl_view = nullptr;
static gboolean g_window_closing = FALSE;

static gboolean destroy_window_idle(gpointer window) {
  if (window != nullptr) {
    gtk_widget_destroy(GTK_WIDGET(window));
  }
  return G_SOURCE_REMOVE;
}

static void finish_window_close(gpointer window) {
  if (g_sub_overlay != nullptr) {
    gtk_widget_hide(g_sub_overlay);
  }
  if (g_vlc_sink != nullptr) {
    homecinema_vlc_x11_sink_shutdown(g_vlc_sink);
  }
  g_timeout_add(120, destroy_window_idle, window);
}

static void on_prepare_quit_done(GObject* source,
                                 GAsyncResult* result,
                                 gpointer window) {
  if (source != nullptr && result != nullptr) {
    g_autoptr(GError) error = nullptr;
    g_autoptr(FlMethodResponse) response =
        fl_method_channel_invoke_method_finish(FL_METHOD_CHANNEL(source),
                                               result, &error);
    if (error != nullptr) {
      g_warning("homecinema: prepareQuit failed: %s", error->message);
    }
    (void)response;
    g_object_unref(source);
  }
  finish_window_close(window);
}

static gboolean on_window_delete(GtkWidget* widget,
                                 GdkEvent* /*event*/,
                                 gpointer /*user_data*/) {
  if (g_window_closing) {
    return FALSE;
  }
  g_window_closing = TRUE;
  gtk_widget_hide(widget);

  if (g_fl_view != nullptr) {
    g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
    FlBinaryMessenger* messenger =
        fl_engine_get_binary_messenger(fl_view_get_engine(g_fl_view));
    FlMethodChannel* channel = fl_method_channel_new(
        messenger, "homecinema/app_quit", FL_METHOD_CODEC(codec));
    g_object_ref(channel);
    fl_method_channel_invoke_method(channel, "prepareQuit", nullptr, nullptr,
                                    on_prepare_quit_done, widget);
  } else {
    finish_window_close(widget);
  }
  return TRUE;
}

static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));

  gboolean use_header_bar = TRUE;
#ifdef GDK_WINDOWING_X11
  GdkScreen* screen = gtk_window_get_screen(window);
  if (GDK_IS_X11_SCREEN(screen)) {
    const gchar* wm_name = gdk_x11_screen_get_window_manager_name(screen);
    if (g_strcmp0(wm_name, "GNOME Shell") != 0) {
      use_header_bar = FALSE;
    }
  }
#endif
  if (use_header_bar) {
    GtkHeaderBar* header_bar = GTK_HEADER_BAR(gtk_header_bar_new());
    gtk_widget_show(GTK_WIDGET(header_bar));
    gtk_header_bar_set_title(header_bar, "homecinema_desktop");
    gtk_header_bar_set_show_close_button(header_bar, TRUE);
    gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));
  } else {
    gtk_window_set_title(window, "homecinema_desktop");
  }

  gtk_window_set_default_size(window, 1280, 720);
  gtk_widget_show(GTK_WIDGET(window));

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  g_fl_view = view;
  g_window_closing = FALSE;

  gtk_widget_show(GTK_WIDGET(view));
  gtk_widget_set_hexpand(GTK_WIDGET(view), TRUE);
  gtk_widget_set_vexpand(GTK_WIDGET(view), TRUE);

  GtkWidget* overlay = gtk_overlay_new();
  gtk_widget_show(overlay);
  gtk_container_add(GTK_CONTAINER(window), overlay);

  // Bottom → top: FlView, VAAPI sink, subtitle overlay.
  // On X11 the sink is its own native window — it must stack above FlView or
  // the opaque Flutter surface completely hides video. Subtitles stay on top.
  gtk_container_add(GTK_CONTAINER(overlay), GTK_WIDGET(view));

  GtkWidget* vlc_sink = homecinema_vlc_x11_sink_new();
  g_vlc_sink = vlc_sink;
  gtk_overlay_add_overlay(GTK_OVERLAY(overlay), vlc_sink);
  gtk_overlay_set_overlay_pass_through(GTK_OVERLAY(overlay), vlc_sink, TRUE);

  GtkWidget* sub_overlay = homecinema_subtitle_overlay_new();
  g_sub_overlay = sub_overlay;
  gtk_overlay_add_overlay(GTK_OVERLAY(overlay), sub_overlay);
  gtk_overlay_set_overlay_pass_through(GTK_OVERLAY(overlay), sub_overlay, TRUE);

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));
  homecinema_vlc_x11_sink_register_channel(view, vlc_sink);
  homecinema_subtitle_overlay_register_channel(view, sub_overlay);

  g_signal_connect(window, "delete-event", G_CALLBACK(on_window_delete),
                   nullptr);

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
    g_warning("Failed to register: %s", error->message);
    *exit_status = 1;
    return TRUE;
  }

  g_application_activate(application);
  *exit_status = 0;
  return TRUE;
}

static void my_application_startup(GApplication* application) {
  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

static void my_application_shutdown(GApplication* application) {
  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line =
      my_application_local_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {}

MyApplication* my_application_new() {
  g_set_prgname(APPLICATION_ID);
  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_NON_UNIQUE, nullptr));
}
