#ifndef HOMECINEMA_SUBTITLE_X11_OVERLAY_H_
#define HOMECINEMA_SUBTITLE_X11_OVERLAY_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

G_BEGIN_DECLS

/// Transparent drawing area stacked **above** the VAAPI VIDEO sink so SRT cues
/// paint on top of the picture (Flutter OverlayEntry cannot — FlView is under
/// the sink).
GtkWidget* homecinema_subtitle_overlay_new(void);

void homecinema_subtitle_overlay_register_channel(FlView* view,
                                                  GtkWidget* overlay);

G_END_DECLS

#endif
