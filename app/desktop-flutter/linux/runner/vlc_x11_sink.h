#ifndef HOMECINEMA_VLC_X11_SINK_H_
#define HOMECINEMA_VLC_X11_SINK_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>
#include <stdint.h>

G_BEGIN_DECLS

/// VIDEO window (libVLC set_xwindow / VAAPI). Full-bleed above FlView; chrome
/// bands are shaped out of this sink only (FlView is never shaped).
GtkWidget* homecinema_vlc_x11_sink_new(void);

uint32_t homecinema_vlc_x11_sink_xid(GtkWidget* sink);

void homecinema_vlc_x11_sink_set_rect(GtkWidget* sink,
                                      int x,
                                      int y,
                                      int width,
                                      int height);

void homecinema_vlc_x11_sink_set_visible(GtkWidget* sink, gboolean visible);

/// Punch chrome bands out of the VIDEO sink (sink-relative). All zeros = full
/// rectangular sink. Never shapes FlView.
void homecinema_vlc_x11_sink_set_chrome_insets(GtkWidget* sink,
                                               int top,
                                               int right,
                                               int bottom,
                                               int left);

/// Hide, clear shape, reset size/margins. Only applies when [owner] matches.
void homecinema_vlc_x11_sink_release(GtkWidget* sink, int64_t owner);

/// Unconditional hide/reset for window teardown (ignore owner). Call from
/// delete-event before FlView/libVLC teardown to avoid hard SEGV on quit.
void homecinema_vlc_x11_sink_shutdown(GtkWidget* sink);

void homecinema_vlc_x11_sink_register_channel(FlView* view, GtkWidget* sink);

G_END_DECLS

#endif
