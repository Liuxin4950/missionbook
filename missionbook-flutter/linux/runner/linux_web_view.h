#ifndef RUNNER_LINUX_WEB_VIEW_H_
#define RUNNER_LINUX_WEB_VIEW_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

// Attaches the development browser channel for the lifetime of parent/view.
void linux_web_view_attach(GtkWindow* parent, FlView* view);

#endif  // RUNNER_LINUX_WEB_VIEW_H_
