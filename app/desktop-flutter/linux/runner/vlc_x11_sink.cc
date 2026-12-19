#include "vlc_x11_sink.h"

#include <cstring>

#ifdef GDK_WINDOWING_X11
#include <X11/Xlib.h>
#include <X11/extensions/shape.h>
#include <gdk/gdkx.h>
#endif

namespace {

struct SinkChannelData {
  GtkWidget* sink = nullptr;
  FlView* view = nullptr;
  int64_t owner = 0;
  int64_t next_owner = 1;
  int applied_top = -1;
  int applied_right = -1;
  int applied_bottom = -1;
  int applied_left = -1;
  int applied_w = -1;
  int applied_h = -1;
};

struct ChromeInsets {
  int top = 0;
  int right = 0;
  int bottom = 0;
  int left = 0;
};

SinkChannelData* channel_of(GtkWidget* sink) {
  if (sink == nullptr) return nullptr;
  return static_cast<SinkChannelData*>(
      g_object_get_data(G_OBJECT(sink), "hc-channel"));
}

ChromeInsets* chrome_of(GtkWidget* sink) {
  return static_cast<ChromeInsets*>(
      g_object_get_data(G_OBJECT(sink), "hc-chrome"));
}

bool owner_ok(SinkChannelData* data, int64_t owner) {
  if (data == nullptr || owner == 0) return false;
  return data->owner == owner;
}

void clear_window_shape(GdkWindow* window) {
  if (window == nullptr) return;
#ifdef GDK_WINDOWING_X11
  if (GDK_IS_X11_WINDOW(window)) {
    Display* dpy = gdk_x11_display_get_xdisplay(gdk_window_get_display(window));
    Window xid = gdk_x11_window_get_xid(window);
    if (dpy != nullptr && xid != 0) {
      XShapeCombineMask(dpy, xid, ShapeBounding, 0, 0, None, ShapeSet);
      XShapeCombineMask(dpy, xid, ShapeClip, 0, 0, None, ShapeSet);
      XFlush(dpy);
      return;
    }
  }
#endif
  gdk_window_shape_combine_region(window, nullptr, 0, 0);
}

void collect_native_windows(GtkWidget* widget, gpointer user_data) {
  auto* out = static_cast<GList**>(user_data);
  if (widget == nullptr) return;
  if (gtk_widget_get_has_window(widget) && gtk_widget_get_realized(widget)) {
    GdkWindow* gw = gtk_widget_get_window(widget);
    if (gw != nullptr) {
      const int w = gdk_window_get_width(gw);
      const int h = gdk_window_get_height(gw);
      if (w >= 64 && h >= 64) {
        *out = g_list_prepend(*out, gw);
      }
    }
  }
  if (GTK_IS_CONTAINER(widget)) {
    gtk_container_forall(GTK_CONTAINER(widget), collect_native_windows,
                         user_data);
  }
}

/// Clear leftover FlView shapes once at register — never reshape FlView for video.
void clear_flutter_shapes(FlView* view) {
  if (view == nullptr) return;
  GList* windows = nullptr;
  collect_native_windows(GTK_WIDGET(view), &windows);
  for (GList* l = windows; l != nullptr; l = l->next) {
    clear_window_shape(static_cast<GdkWindow*>(l->data));
  }
  g_list_free(windows);
}

void apply_sink_shape(GtkWidget* sink, bool force) {
  if (sink == nullptr) return;
  gtk_widget_realize(sink);
  GdkWindow* window = gtk_widget_get_window(sink);
  if (window == nullptr) return;

  auto* c = chrome_of(sink);
  const int top = c ? c->top : 0;
  const int right = c ? c->right : 0;
  const int bottom = c ? c->bottom : 0;
  const int left = c ? c->left : 0;

  const int win_w = gdk_window_get_width(window);
  const int win_h = gdk_window_get_height(window);
  if (win_w <= 1 || win_h <= 1) return;

  auto* data = channel_of(sink);
  if (!force && data != nullptr && data->applied_top == top &&
      data->applied_right == right && data->applied_bottom == bottom &&
      data->applied_left == left && data->applied_w == win_w &&
      data->applied_h == win_h) {
    return;
  }

#ifdef GDK_WINDOWING_X11
  if (GDK_IS_X11_WINDOW(window)) {
    Display* dpy = gdk_x11_display_get_xdisplay(gdk_window_get_display(window));
    Window xid = gdk_x11_window_get_xid(window);
    int shape_event_base = 0;
    int shape_error_base = 0;
    if (dpy != nullptr && xid != 0 &&
        XShapeQueryExtension(dpy, &shape_event_base, &shape_error_base)) {
      if (top <= 0 && right <= 0 && bottom <= 0 && left <= 0) {
        XShapeCombineMask(dpy, xid, ShapeBounding, 0, 0, None, ShapeSet);
        XShapeCombineMask(dpy, xid, ShapeClip, 0, 0, None, ShapeSet);
        XFlush(dpy);
      } else {
        const int ix = left > 0 ? left : 0;
        const int iy = top > 0 ? top : 0;
        const int iw = win_w - ix - (right > 0 ? right : 0);
        const int ih = win_h - iy - (bottom > 0 ? bottom : 0);
        if (iw < 1 || ih < 1) {
          return;
        }
        XRectangle rect;
        rect.x = static_cast<short>(ix);
        rect.y = static_cast<short>(iy);
        rect.width = static_cast<unsigned short>(iw);
        rect.height = static_cast<unsigned short>(ih);
        XShapeCombineRectangles(dpy, xid, ShapeBounding, 0, 0, &rect, 1,
                                ShapeSet, YXBanded);
        XShapeCombineRectangles(dpy, xid, ShapeClip, 0, 0, &rect, 1, ShapeSet,
                                YXBanded);
        XFlush(dpy);
      }
      if (data != nullptr) {
        data->applied_top = top;
        data->applied_right = right;
        data->applied_bottom = bottom;
        data->applied_left = left;
        data->applied_w = win_w;
        data->applied_h = win_h;
      }
      return;
    }
  }
#endif

  if (top <= 0 && right <= 0 && bottom <= 0 && left <= 0) {
    gdk_window_shape_combine_region(window, nullptr, 0, 0);
  } else {
    cairo_rectangle_int_t full{0, 0, win_w, win_h};
    cairo_region_t* region = cairo_region_create_rectangle(&full);
    if (top > 0) {
      cairo_rectangle_int_t band{0, 0, win_w, top < win_h ? top : win_h};
      cairo_region_subtract_rectangle(region, &band);
    }
    if (bottom > 0 && bottom < win_h) {
      cairo_rectangle_int_t band{0, win_h - bottom, win_w, bottom};
      cairo_region_subtract_rectangle(region, &band);
    }
    if (left > 0) {
      cairo_rectangle_int_t band{0, 0, left < win_w ? left : win_w, win_h};
      cairo_region_subtract_rectangle(region, &band);
    }
    if (right > 0 && right < win_w) {
      cairo_rectangle_int_t band{win_w - right, 0, right, win_h};
      cairo_region_subtract_rectangle(region, &band);
    }
    gdk_window_shape_combine_region(window, region, 0, 0);
    cairo_region_destroy(region);
  }
  if (data != nullptr) {
    data->applied_top = top;
    data->applied_right = right;
    data->applied_bottom = bottom;
    data->applied_left = left;
    data->applied_w = win_w;
    data->applied_h = win_h;
  }
}

gboolean on_map_event(GtkWidget* sink, GdkEventAny*, gpointer) {
  apply_sink_shape(sink, true);
  return FALSE;
}

FlMethodResponse* handle_method(SinkChannelData* data, FlMethodCall* call) {
  const gchar* name = fl_method_call_get_name(call);
  auto* args = fl_method_call_get_args(call);

  if (strcmp(name, "acquire") == 0) {
    data->owner = data->next_owner++;
    data->applied_top = data->applied_right = data->applied_bottom =
        data->applied_left = -1;
    data->applied_w = data->applied_h = -1;
    return FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_int(data->owner)));
  }

  if (strcmp(name, "release") == 0) {
    const int64_t owner = fl_value_get_int(fl_value_lookup_string(args, "owner"));
    if (owner_ok(data, owner)) {
      homecinema_vlc_x11_sink_release(data->sink, owner);
    }
    return FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_null()));
  }

  if (strcmp(name, "shutdown") == 0) {
    homecinema_vlc_x11_sink_shutdown(data->sink);
    return FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_null()));
  }

  if (strcmp(name, "xid") == 0) {
    const uint32_t xid = homecinema_vlc_x11_sink_xid(data->sink);
    return FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_int(static_cast<int64_t>(xid))));
  }

  const int64_t owner =
      fl_value_lookup_string(args, "owner") != nullptr
          ? fl_value_get_int(fl_value_lookup_string(args, "owner"))
          : 0;

  if (strcmp(name, "setVisible") == 0) {
    if (!owner_ok(data, owner)) {
      return FL_METHOD_RESPONSE(
          fl_method_success_response_new(fl_value_new_null()));
    }
    const bool visible =
        fl_value_get_bool(fl_value_lookup_string(args, "visible"));
    homecinema_vlc_x11_sink_set_visible(data->sink, visible ? TRUE : FALSE);
    if (visible) {
      apply_sink_shape(data->sink, false);
    } else {
      clear_window_shape(gtk_widget_get_window(data->sink));
      data->applied_top = data->applied_right = data->applied_bottom =
          data->applied_left = -1;
    }
    return FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_null()));
  }

  if (strcmp(name, "setRect") == 0) {
    if (!owner_ok(data, owner)) {
      return FL_METHOD_RESPONSE(
          fl_method_success_response_new(fl_value_new_null()));
    }
    const int x = fl_value_get_int(fl_value_lookup_string(args, "x"));
    const int y = fl_value_get_int(fl_value_lookup_string(args, "y"));
    const int w = fl_value_get_int(fl_value_lookup_string(args, "w"));
    const int h = fl_value_get_int(fl_value_lookup_string(args, "h"));
    homecinema_vlc_x11_sink_set_rect(data->sink, x, y, w, h);
    auto* c = chrome_of(data->sink);
    const bool has_insets =
        c != nullptr && (c->top > 0 || c->right > 0 || c->bottom > 0 || c->left > 0);
    if (has_insets) {
      apply_sink_shape(data->sink, false);
    }
    return FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_null()));
  }

  if (strcmp(name, "setChromeInsets") == 0) {
    if (!owner_ok(data, owner)) {
      return FL_METHOD_RESPONSE(
          fl_method_success_response_new(fl_value_new_null()));
    }
    const int top = fl_value_get_int(fl_value_lookup_string(args, "top"));
    const int right = fl_value_get_int(fl_value_lookup_string(args, "right"));
    const int bottom = fl_value_get_int(fl_value_lookup_string(args, "bottom"));
    const int left = fl_value_get_int(fl_value_lookup_string(args, "left"));
    homecinema_vlc_x11_sink_set_chrome_insets(data->sink, top, right, bottom,
                                              left);
    return FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_null()));
  }

  return FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
}

void method_cb(FlMethodChannel*, FlMethodCall* call, gpointer user_data) {
  auto* data = static_cast<SinkChannelData*>(user_data);
  g_autoptr(FlMethodResponse) response = handle_method(data, call);
  fl_method_call_respond(call, response, nullptr);
}

gboolean on_draw(GtkWidget*, cairo_t* cr, gpointer) {
  cairo_set_source_rgb(cr, 0, 0, 0);
  cairo_paint(cr);
  return FALSE;
}

}  // namespace

GtkWidget* homecinema_vlc_x11_sink_new(void) {
  GtkWidget* sink = gtk_drawing_area_new();
  gtk_widget_set_app_paintable(sink, TRUE);
  gtk_widget_set_halign(sink, GTK_ALIGN_START);
  gtk_widget_set_valign(sink, GTK_ALIGN_START);
  gtk_widget_set_no_show_all(sink, TRUE);
  g_signal_connect(sink, "draw", G_CALLBACK(on_draw), nullptr);
  g_signal_connect(sink, "map-event", G_CALLBACK(on_map_event), nullptr);
  g_object_set_data_full(G_OBJECT(sink), "hc-chrome", g_new0(ChromeInsets, 1),
                         g_free);
  gtk_widget_hide(sink);
  return sink;
}

uint32_t homecinema_vlc_x11_sink_xid(GtkWidget* sink) {
  if (sink == nullptr) return 0;
  gtk_widget_realize(sink);
#ifdef GDK_WINDOWING_X11
  GdkWindow* gdk_window = gtk_widget_get_window(sink);
  if (gdk_window == nullptr || !GDK_IS_X11_WINDOW(gdk_window)) {
    g_warning(
        "homecinema: VLC X11 sink requires GDK_BACKEND=x11 (no XID on Wayland)");
    return 0;
  }
  if (!gdk_window_ensure_native(gdk_window)) {
    g_warning("homecinema: gdk_window_ensure_native failed for VLC sink");
    return 0;
  }
  const uint32_t xid =
      static_cast<uint32_t>(gdk_x11_window_get_xid(gdk_window));
  GtkWidget* toplevel = gtk_widget_get_toplevel(sink);
  if (toplevel != nullptr && gtk_widget_get_realized(toplevel)) {
    GdkWindow* top_win = gtk_widget_get_window(toplevel);
    if (top_win != nullptr && GDK_IS_X11_WINDOW(top_win)) {
      const uint32_t top_xid =
          static_cast<uint32_t>(gdk_x11_window_get_xid(top_win));
      if (xid != 0 && xid == top_xid) {
        g_warning(
            "homecinema: VLC sink XID equals toplevel — refusing (would "
            "reshape the whole app)");
        return 0;
      }
    }
  }
  return xid;
#else
  return 0;
#endif
}

void homecinema_vlc_x11_sink_set_rect(GtkWidget* sink,
                                      int x,
                                      int y,
                                      int width,
                                      int height) {
  if (sink == nullptr) return;
  if (width < 1) width = 1;
  if (height < 1) height = 1;
  if (x < 0) x = 0;
  if (y < 0) y = 0;
  // Position with GTK margins only. Also calling gdk_window_move_resize(x,y)
  // fought overlay allocation and left-aligned / skew-centered the picture.
  gtk_widget_set_size_request(sink, width, height);
  gtk_widget_set_margin_start(sink, x);
  gtk_widget_set_margin_top(sink, y);
  gtk_widget_realize(sink);
  gtk_widget_queue_resize(sink);
#ifdef GDK_WINDOWING_X11
  GdkWindow* window = gtk_widget_get_window(sink);
  if (window != nullptr) {
    // Enforce drawable size only — leave position to margins.
    const int aw = gdk_window_get_width(window);
    const int ah = gdk_window_get_height(window);
    if (aw != width || ah != height) {
      gdk_window_resize(window, width, height);
    }
    Display* dpy =
        gdk_x11_display_get_xdisplay(gdk_window_get_display(window));
    if (dpy != nullptr) {
      XFlush(dpy);
    }
  }
#endif
}

void homecinema_vlc_x11_sink_set_visible(GtkWidget* sink, gboolean visible) {
  if (sink == nullptr) return;
  if (visible) {
    gtk_widget_show(sink);
  } else {
    gtk_widget_hide(sink);
  }
}

void homecinema_vlc_x11_sink_set_chrome_insets(GtkWidget* sink,
                                               int top,
                                               int right,
                                               int bottom,
                                               int left) {
  if (sink == nullptr) return;
  auto* c = chrome_of(sink);
  if (c == nullptr) return;
  c->top = top > 0 ? top : 0;
  c->right = right > 0 ? right : 0;
  c->bottom = bottom > 0 ? bottom : 0;
  c->left = left > 0 ? left : 0;
  apply_sink_shape(sink, false);
}

void homecinema_vlc_x11_sink_release(GtkWidget* sink, int64_t owner) {
  if (sink == nullptr) return;
  auto* data = channel_of(sink);
  if (data != nullptr) {
    if (owner != 0 && data->owner != owner) return;
    data->owner = 0;
    data->applied_top = data->applied_right = data->applied_bottom =
        data->applied_left = -1;
    data->applied_w = data->applied_h = -1;
  }
  auto* c = chrome_of(sink);
  if (c != nullptr) {
    c->top = c->right = c->bottom = c->left = 0;
  }
  clear_window_shape(gtk_widget_get_window(sink));
  gtk_widget_hide(sink);
  gtk_widget_set_size_request(sink, 1, 1);
  gtk_widget_set_margin_start(sink, 0);
  gtk_widget_set_margin_top(sink, 0);
}

void homecinema_vlc_x11_sink_shutdown(GtkWidget* sink) {
  if (sink == nullptr) return;
  // owner=0 → release ignores ownership check and always tears down.
  homecinema_vlc_x11_sink_release(sink, 0);
}

void homecinema_vlc_x11_sink_register_channel(FlView* view, GtkWidget* sink) {
  auto* data = new SinkChannelData{sink, view};
  g_object_set_data(G_OBJECT(sink), "hc-channel", data);
  clear_flutter_shapes(view);
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  FlBinaryMessenger* messenger =
      fl_engine_get_binary_messenger(fl_view_get_engine(view));
  FlMethodChannel* channel = fl_method_channel_new(
      messenger, "homecinema/vlc_x11_sink", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(
      channel, method_cb, data, [](gpointer p) {
        auto* d = static_cast<SinkChannelData*>(p);
        if (d->sink != nullptr) {
          g_object_set_data(G_OBJECT(d->sink), "hc-channel", nullptr);
        }
        delete d;
      });
}
