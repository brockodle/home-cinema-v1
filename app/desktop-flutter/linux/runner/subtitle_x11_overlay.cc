#include "subtitle_x11_overlay.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <string>

#include <pango/pangocairo.h>

#ifdef GDK_WINDOWING_X11
#include <X11/extensions/shape.h>
#include <gdk/gdkx.h>
#endif

namespace {

struct SubOverlayData {
  GtkWidget* overlay = nullptr;
  FlView* view = nullptr;
  std::string text;
  int x = 0;
  int y = 0;
  int w = 1;
  int h = 1;
  bool mapped = false;
  int applied_x = -1;
  int applied_y = -1;
  int applied_w = -1;
  int applied_h = -1;
  // Last ink pill (widget-local) — shapes the GdkWindow to the text, not the stage.
  int pill_x = 0;
  int pill_y = 0;
  int pill_w = 0;
  int pill_h = 0;
};

void clear_to_transparent(cairo_t* cr) {
  cairo_set_operator(cr, CAIRO_OPERATOR_SOURCE);
  cairo_set_source_rgba(cr, 0, 0, 0, 0);
  cairo_paint(cr);
}

void rounded_rect_path(cairo_t* cr, double x, double y, double w, double h,
                       double r) {
  if (r < 0.5) {
    cairo_rectangle(cr, x, y, w, h);
    return;
  }
  const double rr = std::min(r, std::min(w, h) / 2.0);
  cairo_new_sub_path(cr);
  cairo_arc(cr, x + w - rr, y + rr, rr, -G_PI_2, 0);
  cairo_arc(cr, x + w - rr, y + h - rr, rr, 0, G_PI_2);
  cairo_arc(cr, x + rr, y + h - rr, rr, G_PI_2, G_PI);
  cairo_arc(cr, x + rr, y + rr, rr, G_PI, 3 * G_PI_2);
  cairo_close_path(cr);
}

void measure_pill(SubOverlayData* data, int ww, int wh, int* out_tw, int* out_th,
                  int* out_box_x, int* out_box_y, int* out_box_w,
                  int* out_box_h) {
  cairo_surface_t* tmp =
      cairo_image_surface_create(CAIRO_FORMAT_ARGB32, 8, 8);
  cairo_t* cr = cairo_create(tmp);
  PangoLayout* layout = pango_cairo_create_layout(cr);
  PangoFontDescription* font = pango_font_description_new();
  pango_font_description_set_family(font, "Sans");
  pango_font_description_set_weight(font, PANGO_WEIGHT_MEDIUM);
  pango_font_description_set_absolute_size(font, 22 * PANGO_SCALE);
  pango_layout_set_font_description(layout, font);
  pango_font_description_free(font);

  const int maxTextW = std::max(8, ww - 32);
  // Natural width first so the pill hugs the cue (not the full stage).
  pango_layout_set_width(layout, -1);
  pango_layout_set_text(layout, data->text.c_str(), -1);
  int tw = 0;
  int th = 0;
  pango_layout_get_pixel_size(layout, &tw, &th);
  if (tw > maxTextW) {
    pango_layout_set_width(layout, maxTextW * PANGO_SCALE);
    pango_layout_set_wrap(layout, PANGO_WRAP_WORD_CHAR);
    pango_layout_set_alignment(layout, PANGO_ALIGN_CENTER);
    pango_layout_get_pixel_size(layout, &tw, &th);
  }

  const int pad_x = 16;
  const int pad_y = 10;
  int box_w = std::min(ww, tw + 2 * pad_x);
  int box_h = std::min(wh, th + 2 * pad_y);
  int box_x = (ww - box_w) / 2;
  int box_y = (wh - box_h) / 2;
  if (out_tw) *out_tw = tw;
  if (out_th) *out_th = th;
  if (out_box_x) *out_box_x = box_x;
  if (out_box_y) *out_box_y = box_y;
  if (out_box_w) *out_box_w = box_w;
  if (out_box_h) *out_box_h = box_h;

  g_object_unref(layout);
  cairo_destroy(cr);
  cairo_surface_destroy(tmp);
}

void apply_input_passthrough(GtkWidget* w) {
  GdkWindow* window = gtk_widget_get_window(w);
  if (window == nullptr) return;
  cairo_rectangle_int_t empty{0, 0, 0, 0};
  cairo_region_t* region = cairo_region_create_rectangle(&empty);
  gdk_window_input_shape_combine_region(window, region, 0, 0);
  cairo_region_destroy(region);
#ifdef GDK_WINDOWING_X11
  if (GDK_IS_X11_WINDOW(window)) {
    Display* dpy = gdk_x11_display_get_xdisplay(gdk_window_get_display(window));
    Window xid = gdk_x11_window_get_xid(window);
    int shape_event_base = 0;
    int shape_error_base = 0;
    if (dpy != nullptr && xid != 0 &&
        XShapeQueryExtension(dpy, &shape_event_base, &shape_error_base)) {
      XShapeCombineRectangles(dpy, xid, ShapeInput, 0, 0, nullptr, 0, ShapeSet,
                              YXBanded);
      XFlush(dpy);
    }
  }
#endif
}

void apply_pill_bounding_shape(SubOverlayData* data) {
  if (data == nullptr || data->overlay == nullptr) return;
  GdkWindow* window = gtk_widget_get_window(data->overlay);
  if (window == nullptr) return;

  const bool has = !data->text.empty() && data->pill_w > 0 && data->pill_h > 0;
#ifdef GDK_WINDOWING_X11
  if (GDK_IS_X11_WINDOW(window)) {
    Display* dpy = gdk_x11_display_get_xdisplay(gdk_window_get_display(window));
    Window xid = gdk_x11_window_get_xid(window);
    int shape_event_base = 0;
    int shape_error_base = 0;
    if (dpy != nullptr && xid != 0 &&
        XShapeQueryExtension(dpy, &shape_event_base, &shape_error_base)) {
      if (!has) {
        XShapeCombineRectangles(dpy, xid, ShapeBounding, 0, 0, nullptr, 0,
                                ShapeSet, YXBanded);
        XShapeCombineRectangles(dpy, xid, ShapeClip, 0, 0, nullptr, 0, ShapeSet,
                                YXBanded);
      } else {
        XRectangle rect;
        rect.x = static_cast<short>(data->pill_x);
        rect.y = static_cast<short>(data->pill_y);
        rect.width = static_cast<unsigned short>(data->pill_w);
        rect.height = static_cast<unsigned short>(data->pill_h);
        XShapeCombineRectangles(dpy, xid, ShapeBounding, 0, 0, &rect, 1,
                                ShapeSet, YXBanded);
        XShapeCombineRectangles(dpy, xid, ShapeClip, 0, 0, &rect, 1, ShapeSet,
                                YXBanded);
      }
      XFlush(dpy);
      return;
    }
  }
#endif
  if (!has) {
    cairo_rectangle_int_t empty{0, 0, 0, 0};
    cairo_region_t* region = cairo_region_create_rectangle(&empty);
    gdk_window_shape_combine_region(window, region, 0, 0);
    cairo_region_destroy(region);
  } else {
    cairo_rectangle_int_t box{data->pill_x, data->pill_y, data->pill_w,
                              data->pill_h};
    cairo_region_t* region = cairo_region_create_rectangle(&box);
    gdk_window_shape_combine_region(window, region, 0, 0);
    cairo_region_destroy(region);
  }
}

/// Semi-transparent rounded pill sized to the cue ink, centered in the stage.
gboolean on_draw(GtkWidget* widget, cairo_t* cr, gpointer user_data) {
  auto* data = static_cast<SubOverlayData*>(user_data);
  clear_to_transparent(cr);
  if (data == nullptr || data->text.empty()) {
    data->pill_w = data->pill_h = 0;
    apply_pill_bounding_shape(data);
    return FALSE;
  }

  const int ww = gtk_widget_get_allocated_width(widget);
  const int wh = gtk_widget_get_allocated_height(widget);
  if (ww < 8 || wh < 8) return FALSE;

  int tw = 0;
  int th = 0;
  int box_x = 0;
  int box_y = 0;
  int box_w = 0;
  int box_h = 0;
  measure_pill(data, ww, wh, &tw, &th, &box_x, &box_y, &box_w, &box_h);
  data->pill_x = box_x;
  data->pill_y = box_y;
  data->pill_w = box_w;
  data->pill_h = box_h;
  apply_pill_bounding_shape(data);

  PangoLayout* layout = pango_cairo_create_layout(cr);
  PangoFontDescription* font = pango_font_description_new();
  pango_font_description_set_family(font, "Sans");
  pango_font_description_set_weight(font, PANGO_WEIGHT_MEDIUM);
  pango_font_description_set_absolute_size(font, 22 * PANGO_SCALE);
  pango_layout_set_font_description(layout, font);
  pango_font_description_free(font);

  const int maxTextW = std::max(8, ww - 32);
  if (tw + 1 >= maxTextW) {
    pango_layout_set_width(layout, maxTextW * PANGO_SCALE);
    pango_layout_set_wrap(layout, PANGO_WRAP_WORD_CHAR);
    pango_layout_set_alignment(layout, PANGO_ALIGN_CENTER);
  } else {
    pango_layout_set_width(layout, -1);
  }
  pango_layout_set_text(layout, data->text.c_str(), -1);
  pango_layout_get_pixel_size(layout, &tw, &th);

  cairo_set_operator(cr, CAIRO_OPERATOR_OVER);
  rounded_rect_path(cr, box_x, box_y, box_w, box_h, 10.0);
  // ~0.6 opacity as requested (not opaque full-stage black).
  cairo_set_source_rgba(cr, 0, 0, 0, 0.60);
  cairo_fill(cr);

  const double tx = box_x + (box_w - tw) / 2.0;
  const double ty = box_y + (box_h - th) / 2.0;
  cairo_set_source_rgba(cr, 0, 0, 0, 0.75);
  cairo_move_to(cr, tx + 1.0, ty + 1.0);
  pango_cairo_show_layout(cr, layout);
  cairo_set_source_rgba(cr, 1, 1, 1, 1);
  cairo_move_to(cr, tx, ty);
  pango_cairo_show_layout(cr, layout);
  g_object_unref(layout);
  return FALSE;
}

void ensure_rgba_visual(GtkWidget* w) {
  GdkScreen* screen = gtk_widget_get_screen(w);
  if (screen == nullptr) return;
  GdkVisual* visual = gdk_screen_get_rgba_visual(screen);
  if (visual != nullptr) {
    gtk_widget_set_visual(w, visual);
  }
}

void ensure_mapped_geometry(SubOverlayData* data) {
  if (data == nullptr || data->overlay == nullptr) return;
  GtkWidget* w = data->overlay;
  int x = data->x < 0 ? 0 : data->x;
  int y = data->y < 0 ? 0 : data->y;
  int width = data->w > 0 ? data->w : 1;
  int height = data->h > 0 ? data->h : 1;

  const bool geom_changed = !data->mapped || data->applied_x != x ||
                            data->applied_y != y || data->applied_w != width ||
                            data->applied_h != height;
  if (!geom_changed) {
    apply_pill_bounding_shape(data);
    return;
  }

  ensure_rgba_visual(w);
  gtk_widget_set_size_request(w, width, height);
  gtk_widget_set_margin_start(w, x);
  gtk_widget_set_margin_top(w, y);
  gtk_widget_realize(w);
  gtk_widget_queue_resize(w);
  if (!data->mapped) {
    gtk_widget_show(w);
    data->mapped = true;
  }
  apply_input_passthrough(w);
  data->applied_x = x;
  data->applied_y = y;
  data->applied_w = width;
  data->applied_h = height;
  gtk_widget_queue_draw(w);
}

void redraw_text_only(SubOverlayData* data) {
  if (data == nullptr || data->overlay == nullptr) return;
  ensure_mapped_geometry(data);
  gtk_widget_queue_draw(data->overlay);
}

void hide_overlay(SubOverlayData* data) {
  if (data == nullptr || data->overlay == nullptr) return;
  data->text.clear();
  data->pill_w = data->pill_h = 0;
  data->mapped = false;
  data->applied_x = data->applied_y = data->applied_w = data->applied_h = -1;
  gtk_widget_hide(data->overlay);
}

FlMethodResponse* handle_method(SubOverlayData* data, FlMethodCall* call) {
  const gchar* name = fl_method_call_get_name(call);
  FlValue* args = fl_method_call_get_args(call);

  if (strcmp(name, "setText") == 0) {
    const gchar* text = "";
    if (fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
      FlValue* t = fl_value_lookup_string(args, "text");
      if (t != nullptr && fl_value_get_type(t) == FL_VALUE_TYPE_STRING) {
        text = fl_value_get_string(t);
      }
    }
    const std::string next = text != nullptr ? text : "";
    if (data->text == next) {
      return FL_METHOD_RESPONSE(
          fl_method_success_response_new(fl_value_new_null()));
    }
    data->text = next;
    redraw_text_only(data);
    return FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_null()));
  }

  if (strcmp(name, "setRect") == 0) {
    data->x = static_cast<int>(fl_value_get_int(fl_value_lookup_string(args, "x")));
    data->y = static_cast<int>(fl_value_get_int(fl_value_lookup_string(args, "y")));
    data->w = static_cast<int>(fl_value_get_int(fl_value_lookup_string(args, "w")));
    data->h = static_cast<int>(fl_value_get_int(fl_value_lookup_string(args, "h")));
    if (data->w < 1) data->w = 1;
    if (data->h < 1) data->h = 1;
    ensure_mapped_geometry(data);
    return FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_null()));
  }

  if (strcmp(name, "setVisible") == 0) {
    const bool visible =
        fl_value_get_bool(fl_value_lookup_string(args, "visible")) != FALSE;
    if (!visible) {
      data->text.clear();
      data->pill_w = data->pill_h = 0;
    }
    redraw_text_only(data);
    return FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_null()));
  }

  if (strcmp(name, "clear") == 0) {
    data->text.clear();
    data->pill_w = data->pill_h = 0;
    if (data->mapped) {
      apply_pill_bounding_shape(data);
      gtk_widget_queue_draw(data->overlay);
    }
    return FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_null()));
  }

  if (strcmp(name, "release") == 0) {
    hide_overlay(data);
    return FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_null()));
  }

  return FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
}

void method_cb(FlMethodChannel*, FlMethodCall* call, gpointer user_data) {
  auto* data = static_cast<SubOverlayData*>(user_data);
  g_autoptr(FlMethodResponse) response = handle_method(data, call);
  fl_method_call_respond(call, response, nullptr);
}

}  // namespace

GtkWidget* homecinema_subtitle_overlay_new(void) {
  GtkWidget* overlay = gtk_drawing_area_new();
  gtk_widget_set_app_paintable(overlay, TRUE);
  gtk_widget_set_halign(overlay, GTK_ALIGN_START);
  gtk_widget_set_valign(overlay, GTK_ALIGN_START);
  gtk_widget_set_no_show_all(overlay, TRUE);
  ensure_rgba_visual(overlay);
  gtk_widget_hide(overlay);
  return overlay;
}

void homecinema_subtitle_overlay_register_channel(FlView* view,
                                                  GtkWidget* overlay) {
  if (view == nullptr || overlay == nullptr) return;
  auto* data = new SubOverlayData();
  data->overlay = overlay;
  data->view = view;
  g_object_set_data_full(
      G_OBJECT(overlay), "hc-sub-data", data, [](gpointer p) {
        delete static_cast<SubOverlayData*>(p);
      });
  g_signal_connect(overlay, "draw", G_CALLBACK(on_draw), data);

  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  FlMethodChannel* channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "homecinema/subtitle_x11_overlay", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(channel, method_cb, data, nullptr);
}
