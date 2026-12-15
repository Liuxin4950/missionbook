#include "linux_web_view.h"

#include <webkit2/webkit2.h>

#include <algorithm>
#include <cmath>
#include <cstring>
#include <limits>
#include <string>
#include <utility>
#include <vector>

namespace {

constexpr char kChannelName[] = "mission_book/linux_web_view";
constexpr char kStateKey[] = "missionbook-linux-web-view-state";

struct DownloadState {
  WebKitDownload* download = nullptr;  // Owned until finished or close.
  GtkWidget* dialog = nullptr;
};

struct WebViewState {
  GtkWindow* parent = nullptr;  // Owns this state through object data.
  FlView* view = nullptr;       // Weak pointer; disconnected on destroy.
  FlMethodChannel* channel = nullptr;
  WebKitWebContext* context = nullptr;
  GtkWidget* window = nullptr;
  WebKitWebView* web_view = nullptr;
  // Only the origin is retained in memory, never the launch URL or its token.
  std::string base_scheme;
  std::string base_host;
  guint base_port = 0;
  std::vector<DownloadState*> downloads;
  double rel_x = 0;
  double rel_y = 0;
  double rel_width = 0;
  double rel_height = 0;
  int last_progress = -1;
  bool bounds_set = false;
  bool want_visible = false;
  bool parent_iconified = false;
  bool parent_mapped = false;
  bool disposed = false;
  bool closing = false;
  guint update_source = 0;
  guint map_fix_source = 0;
};

FlValue* lookup_arg(FlValue* args, const char* key) {
  if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_MAP) {
    return nullptr;
  }
  return fl_value_lookup_string(args, key);
}

const gchar* lookup_string(FlValue* args, const char* key) {
  FlValue* value = lookup_arg(args, key);
  return value != nullptr && fl_value_get_type(value) == FL_VALUE_TYPE_STRING
             ? fl_value_get_string(value)
             : nullptr;
}

double lookup_double(FlValue* args, const char* key) {
  FlValue* value = lookup_arg(args, key);
  if (value != nullptr) {
    if (fl_value_get_type(value) == FL_VALUE_TYPE_FLOAT) {
      return fl_value_get_float(value);
    }
    if (fl_value_get_type(value) == FL_VALUE_TYPE_INT) {
      return static_cast<double>(fl_value_get_int(value));
    }
  }
  return std::numeric_limits<double>::quiet_NaN();
}

void cancel_updates(WebViewState* state) {
  if (state->update_source != 0) {
    g_source_remove(state->update_source);
    state->update_source = 0;
  }
  if (state->map_fix_source != 0) {
    g_source_remove(state->map_fix_source);
    state->map_fix_source = 0;
  }
}

void hide_window(WebViewState* state) {
  if (state->window != nullptr) gtk_widget_hide(state->window);
}

void update_window_geometry(WebViewState* state);

gboolean update_idle_cb(gpointer user_data) {
  auto* state = static_cast<WebViewState*>(user_data);
  state->update_source = 0;
  update_window_geometry(state);
  return G_SOURCE_REMOVE;
}

void schedule_update(WebViewState* state) {
  if (state->disposed || state->closing || state->update_source != 0 ||
      state->window == nullptr) {
    return;
  }
  state->update_source =
      g_idle_add_full(G_PRIORITY_DEFAULT_IDLE, update_idle_cb, state, nullptr);
}

gboolean map_fix_idle_cb(gpointer user_data) {
  auto* state = static_cast<WebViewState*>(user_data);
  state->map_fix_source = 0;
  update_window_geometry(state);
  return G_SOURCE_REMOVE;
}

void update_window_geometry(WebViewState* state) {
  if (state->disposed || state->closing || state->window == nullptr) return;
  if (!state->want_visible || !state->bounds_set || state->parent_iconified ||
      !state->parent_mapped || state->view == nullptr ||
      !gtk_widget_get_mapped(GTK_WIDGET(state->view)) ||
      !gtk_widget_get_realized(GTK_WIDGET(state->parent))) {
    hide_window(state);
    return;
  }
  GdkWindow* parent_gdk = gtk_widget_get_window(GTK_WIDGET(state->parent));
  if (parent_gdk == nullptr) {
    hide_window(state);
    return;
  }

  const gint view_w = gtk_widget_get_allocated_width(GTK_WIDGET(state->view));
  const gint view_h = gtk_widget_get_allocated_height(GTK_WIDGET(state->view));
  if (view_w <= 0 || view_h <= 0) {
    hide_window(state);
    return;
  }
  // Validate before arithmetic/casts, then clamp every edge in logical pixels.
  const double right_edge = state->rel_x + state->rel_width;
  const double bottom_edge = state->rel_y + state->rel_height;
  if (!std::isfinite(state->rel_x) || !std::isfinite(state->rel_y) ||
      !std::isfinite(state->rel_width) || !std::isfinite(state->rel_height) ||
      !std::isfinite(right_edge) || !std::isfinite(bottom_edge) ||
      state->rel_width <= 0 || state->rel_height <= 0) {
    hide_window(state);
    return;
  }
  const auto clamp_edge = [](double edge, gint limit) {
    return static_cast<gint>(
        std::lround(std::max(0.0, std::min(edge, static_cast<double>(limit)))));
  };
  const gint left = clamp_edge(state->rel_x, view_w);
  const gint top = clamp_edge(state->rel_y, view_h);
  const gint right = clamp_edge(right_edge, view_w);
  const gint bottom = clamp_edge(bottom_edge, view_h);
  if (right <= left || bottom <= top) {
    hide_window(state);
    return;
  }

  gint origin_x = 0, origin_y = 0;
  if (!gdk_window_get_origin(parent_gdk, &origin_x, &origin_y)) {
    hide_window(state);
    return;
  }
  gint offset_x = 0, offset_y = 0;
  if (!gtk_widget_translate_coordinates(GTK_WIDGET(state->view),
                                        GTK_WIDGET(state->parent), 0, 0,
                                        &offset_x, &offset_y)) {
    hide_window(state);
    return;
  }
  // GDK origin, GTK allocation and Flutter bounds already use logical pixels.
  const gint64 x = static_cast<gint64>(origin_x) + offset_x + left;
  const gint64 y = static_cast<gint64>(origin_y) + offset_y + top;
  if (x < G_MININT || x > G_MAXINT || y < G_MININT || y > G_MAXINT ||
      x + (right - left) > G_MAXINT || y + (bottom - top) > G_MAXINT) {
    hide_window(state);
    return;
  }
  GtkWindow* window = GTK_WINDOW(state->window);
  gint current_width = 0, current_height = 0;
  gtk_window_get_size(window, &current_width, &current_height);
  gtk_window_move(window, static_cast<gint>(x), static_cast<gint>(y));
  if (current_width != right - left || current_height != bottom - top) {
    gtk_window_resize(window, right - left, bottom - top);
  }
  if (!gtk_widget_get_visible(state->window)) {
    gtk_widget_show_all(state->window);
    gtk_window_move(window, static_cast<gint>(x), static_cast<gint>(y));
    if (state->map_fix_source == 0) {
      state->map_fix_source = g_idle_add_full(
          G_PRIORITY_DEFAULT_IDLE, map_fix_idle_cb, state, nullptr);
    }
  }
}

gboolean parent_configure_cb(GtkWidget*, GdkEvent*, gpointer user_data) {
  schedule_update(static_cast<WebViewState*>(user_data));
  return FALSE;
}

gboolean parent_state_cb(GtkWidget*, GdkEventWindowState* event,
                         gpointer user_data) {
  auto* state = static_cast<WebViewState*>(user_data);
  state->parent_iconified =
      (event->new_window_state & GDK_WINDOW_STATE_ICONIFIED) != 0;
  if (state->parent_iconified) hide_window(state);
  schedule_update(state);
  return FALSE;
}

gboolean parent_map_cb(GtkWidget*, GdkEvent*, gpointer user_data) {
  auto* state = static_cast<WebViewState*>(user_data);
  state->parent_mapped = true;
  schedule_update(state);
  return FALSE;
}

gboolean parent_unmap_cb(GtkWidget*, GdkEvent*, gpointer user_data) {
  auto* state = static_cast<WebViewState*>(user_data);
  state->parent_mapped = false;
  hide_window(state);
  schedule_update(state);
  return FALSE;
}

void view_size_allocate_cb(GtkWidget*, GtkAllocation*, gpointer user_data) {
  schedule_update(static_cast<WebViewState*>(user_data));
}

void view_map_cb(GtkWidget*, gpointer user_data) {
  schedule_update(static_cast<WebViewState*>(user_data));
}

void view_unmap_cb(GtkWidget*, gpointer user_data) {
  hide_window(static_cast<WebViewState*>(user_data));
}

void apply_bounds_from_args(WebViewState* state, FlValue* args) {
  if (lookup_arg(args, "x") != nullptr || lookup_arg(args, "y") != nullptr ||
      lookup_arg(args, "width") != nullptr ||
      lookup_arg(args, "height") != nullptr) {
    // A partial/malformed rectangle must not reuse stale visible bounds.
    state->rel_x = lookup_double(args, "x");
    state->rel_y = lookup_double(args, "y");
    state->rel_width = lookup_double(args, "width");
    state->rel_height = lookup_double(args, "height");
    state->bounds_set =
        std::isfinite(state->rel_x) && std::isfinite(state->rel_y) &&
        std::isfinite(state->rel_width) && std::isfinite(state->rel_height) &&
        std::isfinite(state->rel_x + state->rel_width) &&
        std::isfinite(state->rel_y + state->rel_height) &&
        state->rel_width > 0 && state->rel_height > 0;
  }
  FlValue* visible = lookup_arg(args, "visible");
  if (visible != nullptr) {
    state->want_visible = fl_value_get_type(visible) == FL_VALUE_TYPE_BOOL &&
                          fl_value_get_bool(visible);
  }
  if (!state->bounds_set || !state->want_visible) hide_window(state);
}

bool is_loopback_host(const std::string& host) {
  return host == "127.0.0.1" || g_ascii_strcasecmp(host.c_str(), "localhost") == 0 ||
         host == "::1";
}

bool is_http_uri(GUri* uri) {
  if (uri == nullptr) return false;
  const gchar* scheme = g_uri_get_scheme(uri);
  const gchar* host = g_uri_get_host(uri);
  return scheme != nullptr && host != nullptr && *host != '\0' &&
         (g_ascii_strcasecmp(scheme, "http") == 0 ||
          g_ascii_strcasecmp(scheme, "https") == 0);
}

guint effective_port(GUri* uri) {
  const gint port = g_uri_get_port(uri);
  if (port > 0) return static_cast<guint>(port);
  const gchar* scheme = g_uri_get_scheme(uri);
  return scheme != nullptr && g_ascii_strcasecmp(scheme, "https") == 0
             ? 443
             : 80;
}

bool is_internal_uri(WebViewState* state, const gchar* uri_string) {
  if (uri_string == nullptr) return false;
  g_autoptr(GUri) target = g_uri_parse(uri_string, G_URI_FLAGS_NONE, nullptr);
  if (target == nullptr) return false;
  const gchar* scheme = g_uri_get_scheme(target);
  if (scheme == nullptr) return false;
  if (g_ascii_strcasecmp(scheme, "about") == 0 ||
      g_ascii_strcasecmp(scheme, "blob") == 0 ||
      g_ascii_strcasecmp(scheme, "data") == 0) {
    return true;
  }
  if (!is_http_uri(target) || state->base_scheme.empty() ||
      g_ascii_strcasecmp(scheme, state->base_scheme.c_str()) != 0 ||
      effective_port(target) != state->base_port) {
    return false;
  }
  const std::string target_host = g_uri_get_host(target);
  return (is_loopback_host(target_host) && is_loopback_host(state->base_host)) ||
         g_ascii_strcasecmp(target_host.c_str(), state->base_host.c_str()) == 0;
}

void open_external_uri(WebViewState* state, const gchar* uri) {
  if (state->disposed || state->closing || uri == nullptr) return;
  g_autoptr(GUri) parsed = g_uri_parse(uri, G_URI_FLAGS_NONE, nullptr);
  if (!is_http_uri(parsed)) return;
  g_autoptr(GError) error = nullptr;
  gtk_show_uri_on_window(state->parent, uri, GDK_CURRENT_TIME, &error);
}

// Takes ownership of extra; the channel itself only borrows the final map.
void send_event(WebViewState* state, const char* type, FlValue* extra = nullptr) {
  g_autoptr(FlValue) owned_extra = extra;
  if (state->channel == nullptr || state->disposed || state->closing) return;
  g_autoptr(FlValue) event = fl_value_new_map();
  fl_value_set_string_take(event, "type", fl_value_new_string(type));
  if (extra != nullptr && fl_value_get_type(extra) == FL_VALUE_TYPE_MAP) {
    for (size_t i = 0; i < fl_value_get_length(extra); ++i) {
      fl_value_set(event, fl_value_get_map_key(extra, i),
                   fl_value_get_map_value(extra, i));
    }
  }
  fl_method_channel_invoke_method(state->channel, "event", event, nullptr,
                                  nullptr, nullptr);
}

void send_progress(WebViewState* state, int progress) {
  if (progress == state->last_progress) return;
  state->last_progress = progress;
  FlValue* extra = fl_value_new_map();
  fl_value_set_string_take(extra, "progress", fl_value_new_int(progress));
  send_event(state, "progress", extra);
}

gboolean decide_policy_cb(WebKitWebView* web_view, WebKitPolicyDecision* decision,
                          WebKitPolicyDecisionType decision_type,
                          gpointer user_data) {
  auto* state = static_cast<WebViewState*>(user_data);
  if (state->disposed || state->closing) {
    webkit_policy_decision_ignore(decision);
    return TRUE;
  }
  if (decision_type == WEBKIT_POLICY_DECISION_TYPE_RESPONSE) {
    auto* response = WEBKIT_RESPONSE_POLICY_DECISION(decision);
    if (!webkit_response_policy_decision_is_mime_type_supported(response)) {
      webkit_policy_decision_download(decision);
      return TRUE;
    }
    // Preserve WebKit's built-in handling of Content-Disposition/download links.
    return FALSE;
  }
  if (decision_type != WEBKIT_POLICY_DECISION_TYPE_NAVIGATION_ACTION &&
      decision_type != WEBKIT_POLICY_DECISION_TYPE_NEW_WINDOW_ACTION) {
    return FALSE;
  }
  WebKitNavigationAction* action =
      webkit_navigation_policy_decision_get_navigation_action(
          WEBKIT_NAVIGATION_POLICY_DECISION(decision));
  WebKitURIRequest* request =
      action != nullptr ? webkit_navigation_action_get_request(action) : nullptr;
  const gchar* uri =
      request != nullptr ? webkit_uri_request_get_uri(request) : nullptr;
  if (decision_type == WEBKIT_POLICY_DECISION_TYPE_NAVIGATION_ACTION &&
      is_internal_uri(state, uri)) {
    webkit_policy_decision_use(decision);
  } else {
    if (is_internal_uri(state, uri)) {
      webkit_web_view_load_uri(web_view, uri);
    } else {
      open_external_uri(state, uri);
    }
    webkit_policy_decision_ignore(decision);
  }
  return TRUE;
}

WebKitWebView* create_web_view_cb(WebKitWebView*, WebKitNavigationAction* action,
                                 gpointer user_data) {
  auto* state = static_cast<WebViewState*>(user_data);
  if (state->disposed || state->closing) return nullptr;
  WebKitURIRequest* request =
      action != nullptr ? webkit_navigation_action_get_request(action) : nullptr;
  const gchar* uri =
      request != nullptr ? webkit_uri_request_get_uri(request) : nullptr;
  if (uri != nullptr) {
    if (is_internal_uri(state, uri) && state->web_view != nullptr) {
      webkit_web_view_load_uri(state->web_view, uri);
    } else {
      open_external_uri(state, uri);
    }
  }
  return nullptr;
}

gboolean permission_request_cb(WebKitWebView* web_view,
                               WebKitPermissionRequest* request,
                               gpointer user_data) {
  auto* state = static_cast<WebViewState*>(user_data);
  if (!state->disposed && !state->closing &&
      WEBKIT_IS_USER_MEDIA_PERMISSION_REQUEST(request) &&
      is_internal_uri(state, webkit_web_view_get_uri(web_view))) {
    webkit_permission_request_allow(request);
  } else {
    webkit_permission_request_deny(request);
  }
  return TRUE;
}

void load_changed_cb(WebKitWebView* web_view, WebKitLoadEvent load_event,
                     gpointer user_data) {
  auto* state = static_cast<WebViewState*>(user_data);
  if (load_event == WEBKIT_LOAD_STARTED) {
    state->last_progress = -1;
    send_progress(state, 0);
  } else if (load_event == WEBKIT_LOAD_FINISHED) {
    send_progress(state, 100);
    FlValue* extra = fl_value_new_map();
    const gchar* uri = webkit_web_view_get_uri(web_view);
    fl_value_set_string_take(extra, "url",
                             fl_value_new_string(uri != nullptr ? uri : ""));
    send_event(state, "pageFinished", extra);
  }
}

gboolean load_failed_cb(WebKitWebView*, WebKitLoadEvent, const gchar*,
                        GError* error, gpointer user_data) {
  if (error == nullptr ||
      (error->domain == webkit_network_error_quark() &&
       error->code == WEBKIT_NETWORK_ERROR_CANCELLED) ||
      (error->domain == webkit_policy_error_quark() &&
       error->code == WEBKIT_POLICY_ERROR_FRAME_LOAD_INTERRUPTED_BY_POLICY_CHANGE)) {
    return FALSE;
  }
  FlValue* extra = fl_value_new_map();
  fl_value_set_string_take(
      extra, "description",
      fl_value_new_string(error->message != nullptr ? error->message : ""));
  send_event(static_cast<WebViewState*>(user_data), "loadFailed", extra);
  return TRUE;
}

void web_process_terminated_cb(WebKitWebView*, WebKitWebProcessTerminationReason,
                               gpointer user_data) {
  FlValue* extra = fl_value_new_map();
  fl_value_set_string_take(extra, "description",
                           fl_value_new_string("页面进程异常退出，请重试加载。"));
  send_event(static_cast<WebViewState*>(user_data), "loadFailed", extra);
}

void progress_notify_cb(GObject* object, GParamSpec*, gpointer user_data) {
  const double raw =
      webkit_web_view_get_estimated_load_progress(WEBKIT_WEB_VIEW(object));
  if (!std::isfinite(raw)) return;
  const int progress =
      static_cast<int>(std::lround(std::max(0.0, std::min(raw, 1.0)) * 100.0));
  send_progress(static_cast<WebViewState*>(user_data), progress);
}

void destroy_download_dialog(DownloadState* download) {
  if (download->dialog == nullptr) return;
  GtkWidget* dialog = download->dialog;
  download->dialog = nullptr;
  g_signal_handlers_disconnect_by_data(dialog, download);
  gtk_widget_destroy(dialog);
}

void free_download(DownloadState* download, bool cancel) {
  g_signal_handlers_disconnect_by_data(download->download, download);
  destroy_download_dialog(download);
  if (cancel) webkit_download_cancel(download->download);
  g_object_unref(download->download);
  delete download;
}

void download_finished_cb(WebKitDownload* download, gpointer user_data) {
  auto* state = static_cast<WebViewState*>(user_data);
  const auto found = std::find_if(
      state->downloads.begin(), state->downloads.end(),
      [download](DownloadState* entry) { return entry->download == download; });
  if (found == state->downloads.end()) return;
  DownloadState* entry = *found;
  state->downloads.erase(found);
  g_signal_handlers_disconnect_by_data(download, state);
  free_download(entry, false);
}

void download_dialog_response_cb(GtkDialog* dialog, gint response,
                                 gpointer user_data) {
  auto* entry = static_cast<DownloadState*>(user_data);
  // No nested GTK main loop: close/dispose can safely cancel the pending chooser.
  g_autoptr(WebKitDownload) download =
      WEBKIT_DOWNLOAD(g_object_ref(entry->download));
  g_autofree gchar* uri = response == GTK_RESPONSE_ACCEPT
                             ? gtk_file_chooser_get_uri(GTK_FILE_CHOOSER(dialog))
                             : nullptr;
  destroy_download_dialog(entry);
  // Setting a destination or cancelling can synchronously emit finished; do not
  // access entry after either operation.
  if (uri != nullptr) {
    webkit_download_set_allow_overwrite(download, TRUE);
    webkit_download_set_destination(download, uri);
  } else {
    webkit_download_cancel(download);
  }
}

void download_dialog_destroy_cb(GtkWidget* dialog, gpointer user_data) {
  auto* entry = static_cast<DownloadState*>(user_data);
  g_autoptr(WebKitDownload) download =
      WEBKIT_DOWNLOAD(g_object_ref(entry->download));
  g_signal_handlers_disconnect_by_data(dialog, entry);
  entry->dialog = nullptr;
  webkit_download_cancel(download);
}

gboolean download_decide_destination_cb(WebKitDownload* download,
                                         const gchar* suggested_filename,
                                         gpointer user_data) {
  auto* entry = static_cast<DownloadState*>(user_data);
  if (entry->dialog != nullptr) return TRUE;
  WebKitWebView* view = webkit_download_get_web_view(download);
  GtkWidget* toplevel = view != nullptr ? gtk_widget_get_toplevel(GTK_WIDGET(view))
                                      : nullptr;
  if (toplevel == nullptr || !GTK_IS_WINDOW(toplevel) ||
      gtk_widget_in_destruction(toplevel)) {
    webkit_download_cancel(download);
    return TRUE;
  }
  GtkWidget* dialog = gtk_file_chooser_dialog_new(
      "保存文件", GTK_WINDOW(toplevel), GTK_FILE_CHOOSER_ACTION_SAVE,
      "取消", GTK_RESPONSE_CANCEL, "保存", GTK_RESPONSE_ACCEPT, nullptr);
  entry->dialog = dialog;
  gtk_window_set_modal(GTK_WINDOW(dialog), TRUE);
  gtk_window_set_destroy_with_parent(GTK_WINDOW(dialog), TRUE);
  GtkFileChooser* chooser = GTK_FILE_CHOOSER(dialog);
  gtk_file_chooser_set_local_only(chooser, TRUE);
  gtk_file_chooser_set_do_overwrite_confirmation(chooser, TRUE);
  // The signal supplies the filename for both blob and HTTP downloads.
  g_autofree gchar* filename = g_path_get_basename(
      suggested_filename != nullptr && *suggested_filename != '\0'
          ? suggested_filename
          : "download");
  gtk_file_chooser_set_current_name(
      chooser, std::strcmp(filename, ".") == 0 || std::strcmp(filename, "..") == 0
                   ? "download"
                   : filename);
  const gchar* folder = g_get_user_special_dir(G_USER_DIRECTORY_DOWNLOAD);
  if (folder != nullptr) gtk_file_chooser_set_current_folder(chooser, folder);
  g_signal_connect(dialog, "response", G_CALLBACK(download_dialog_response_cb),
                   entry);
  g_signal_connect(dialog, "destroy", G_CALLBACK(download_dialog_destroy_cb),
                   entry);
  gtk_widget_show(dialog);
  // WebKit >= 2.40 keeps the download pending until destination/cancel.
  return TRUE;
}

void download_started_cb(WebKitWebContext*, WebKitDownload* download,
                          gpointer user_data) {
  auto* state = static_cast<WebViewState*>(user_data);
  if (state->disposed || state->closing || state->web_view == nullptr ||
      webkit_download_get_web_view(download) != state->web_view) {
    webkit_download_cancel(download);
    return;
  }
  auto* entry = new DownloadState();
  entry->download = WEBKIT_DOWNLOAD(g_object_ref(download));
  state->downloads.push_back(entry);
  g_signal_connect(download, "decide-destination",
                   G_CALLBACK(download_decide_destination_cb), entry);
  g_signal_connect(download, "finished", G_CALLBACK(download_finished_cb), state);
}

void cancel_downloads(WebViewState* state) {
  const auto downloads = std::move(state->downloads);
  state->downloads.clear();
  for (DownloadState* entry : downloads) {
    g_signal_handlers_disconnect_by_data(entry->download, state);
    free_download(entry, true);
  }
}

void close_window(WebViewState* state) {
  if (state->closing) return;
  state->closing = true;
  state->want_visible = false;
  state->bounds_set = false;
  cancel_updates(state);
  if (state->context != nullptr) {
    g_signal_handlers_disconnect_by_data(state->context, state);
  }
  if (state->web_view != nullptr) {
    g_signal_handlers_disconnect_by_data(state->web_view, state);
    webkit_web_view_stop_loading(state->web_view);
  }
  cancel_downloads(state);
  if (state->window != nullptr) {
    GtkWidget* window = state->window;
    state->window = nullptr;
    state->web_view = nullptr;
    g_signal_handlers_disconnect_by_data(window, state);
    gtk_widget_destroy(window);
  }
  g_clear_object(&state->context);
  state->base_scheme.clear();
  state->base_host.clear();
  state->base_port = 0;
  state->last_progress = -1;
  state->closing = false;
}

void window_destroyed_cb(GtkWidget* window, gpointer user_data) {
  auto* state = static_cast<WebViewState*>(user_data);
  // The window may also be destroyed by its parent or the window manager.
  g_signal_handlers_disconnect_by_data(window, state);
  state->window = nullptr;
  close_window(state);
  state->web_view = nullptr;
  send_event(state, "closed");
}

gboolean window_delete_cb(GtkWidget*, GdkEvent*, gpointer user_data) {
  auto* state = static_cast<WebViewState*>(user_data);
  close_window(state);
  send_event(state, "closed");
  return TRUE;
}

void ensure_window(WebViewState* state) {
  if (state->window != nullptr) return;
  g_autofree gchar* data_dir = g_build_filename(
      g_get_user_data_dir(), "mission_book", "development_web", nullptr);
  g_autofree gchar* cache_dir = g_build_filename(
      g_get_user_cache_dir(), "mission_book", "development_web", nullptr);
  g_autoptr(WebKitWebsiteDataManager) data_manager =
      webkit_website_data_manager_new("base-data-directory", data_dir,
                                      "base-cache-directory", cache_dir, nullptr);
  state->context = webkit_web_context_new_with_website_data_manager(data_manager);
  g_signal_connect(state->context, "download-started",
                   G_CALLBACK(download_started_cb), state);

  // Keep a real transient toplevel: embedding in FlView is covered by Impeller.
  GtkWidget* window = gtk_window_new(GTK_WINDOW_TOPLEVEL);
  gtk_window_set_decorated(GTK_WINDOW(window), FALSE);
  gtk_window_set_transient_for(GTK_WINDOW(window), state->parent);
  gtk_window_set_destroy_with_parent(GTK_WINDOW(window), TRUE);
  gtk_window_set_skip_taskbar_hint(GTK_WINDOW(window), TRUE);
  gtk_window_set_skip_pager_hint(GTK_WINDOW(window), TRUE);
  gtk_window_set_type_hint(GTK_WINDOW(window), GDK_WINDOW_TYPE_HINT_UTILITY);
  gtk_window_set_accept_focus(GTK_WINDOW(window), TRUE);
  gtk_window_set_focus_on_map(GTK_WINDOW(window), FALSE);
  gtk_window_set_gravity(GTK_WINDOW(window), GDK_GRAVITY_NORTH_WEST);
  gtk_window_set_role(GTK_WINDOW(window), "missionbook-dsh");

  WebKitWebView* web_view =
      WEBKIT_WEB_VIEW(webkit_web_view_new_with_context(state->context));
  WebKitSettings* settings = webkit_web_view_get_settings(web_view);
  webkit_settings_set_enable_javascript(settings, TRUE);
  webkit_settings_set_javascript_can_open_windows_automatically(settings, TRUE);
  gtk_widget_set_size_request(GTK_WIDGET(web_view), 1, 1);
  g_signal_connect(web_view, "decide-policy", G_CALLBACK(decide_policy_cb), state);
  g_signal_connect(web_view, "create", G_CALLBACK(create_web_view_cb), state);
  g_signal_connect(web_view, "permission-request",
                   G_CALLBACK(permission_request_cb), state);
  g_signal_connect(web_view, "load-changed", G_CALLBACK(load_changed_cb), state);
  g_signal_connect(web_view, "load-failed", G_CALLBACK(load_failed_cb), state);
  g_signal_connect(web_view, "web-process-terminated",
                   G_CALLBACK(web_process_terminated_cb), state);
  g_signal_connect(web_view, "notify::estimated-load-progress",
                   G_CALLBACK(progress_notify_cb), state);
  // Leave run-file-chooser unhandled to retain WebKit's default file input UI.
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(web_view));
  g_signal_connect(window, "delete-event", G_CALLBACK(window_delete_cb), state);
  g_signal_connect(window, "destroy", G_CALLBACK(window_destroyed_cb), state);
  state->window = window;
  state->web_view = web_view;
}

void respond(FlMethodCall* call, FlMethodResponse* response) {
  g_autoptr(FlMethodResponse) owned_response = response;
  g_autoptr(GError) error = nullptr;
  if (!fl_method_call_respond(call, response, &error)) {
    g_warning("Failed to respond to Linux web view method call: %s",
              error != nullptr ? error->message : "unknown");
  }
}

// Takes ownership of result; success_response_new itself only refs it.
void respond_success(FlMethodCall* call, FlValue* result) {
  g_autoptr(FlValue) owned_result = result;
  respond(call, FL_METHOD_RESPONSE(fl_method_success_response_new(result)));
}

void respond_error(FlMethodCall* call, const char* code, const char* message) {
  respond(call, FL_METHOD_RESPONSE(
                    fl_method_error_response_new(code, message, nullptr)));
}

void method_call_cb(FlMethodChannel*, FlMethodCall* method_call,
                    gpointer user_data) {
  auto* state = static_cast<WebViewState*>(user_data);
  if (state->disposed || state->view == nullptr) {
    respond_error(method_call, "disposed", "The Linux web view is disposed.");
    return;
  }
  const gchar* method = fl_method_call_get_name(method_call);
  FlValue* args = fl_method_call_get_args(method_call);
  if (std::strcmp(method, "open") == 0) {
    const gchar* url = lookup_string(args, "url");
    g_autoptr(GUri) uri =
        url != nullptr ? g_uri_parse(url, G_URI_FLAGS_NONE, nullptr) : nullptr;
    if (!is_http_uri(uri)) {
      respond_error(method_call, "invalid_args", "Expected an HTTP(S) web view URL.");
      return;
    }
    state->base_scheme = g_uri_get_scheme(uri);
    state->base_host = g_uri_get_host(uri);
    state->base_port = effective_port(uri);
    apply_bounds_from_args(state, args);
    ensure_window(state);
    webkit_web_view_load_uri(state->web_view, url);
    schedule_update(state);
    respond_success(method_call, fl_value_new_bool(TRUE));
    return;
  }
  if (std::strcmp(method, "setBounds") == 0) {
    apply_bounds_from_args(state, args);
    schedule_update(state);
    respond_success(method_call, fl_value_new_bool(TRUE));
    return;
  }
  if (std::strcmp(method, "reload") == 0) {
    if (state->web_view != nullptr) webkit_web_view_reload(state->web_view);
    respond_success(method_call, fl_value_new_bool(TRUE));
    return;
  }
  if (std::strcmp(method, "goBack") == 0) {
    const bool navigated = state->web_view != nullptr &&
                           webkit_web_view_can_go_back(state->web_view);
    if (navigated) webkit_web_view_go_back(state->web_view);
    respond_success(method_call, fl_value_new_bool(navigated));
    return;
  }
  if (std::strcmp(method, "close") == 0) {
    close_window(state);
    respond_success(method_call, fl_value_new_bool(TRUE));
    return;
  }
  respond(method_call,
          FL_METHOD_RESPONSE(fl_method_not_implemented_response_new()));
}

void dispose_state(WebViewState* state) {
  if (state->disposed) return;
  state->disposed = true;
  if (state->channel != nullptr) {
    fl_method_channel_set_method_call_handler(state->channel, nullptr, nullptr,
                                              nullptr);
    g_clear_object(&state->channel);
  }
  close_window(state);
  g_signal_handlers_disconnect_by_data(state->parent, state);
  if (state->view != nullptr) {
    g_signal_handlers_disconnect_by_data(state->view, state);
    g_object_remove_weak_pointer(G_OBJECT(state->view),
                                 reinterpret_cast<gpointer*>(&state->view));
    state->view = nullptr;
  }
}

void owner_destroyed_cb(GtkWidget*, gpointer user_data) {
  dispose_state(static_cast<WebViewState*>(user_data));
}

void state_free(gpointer user_data) {
  auto* state = static_cast<WebViewState*>(user_data);
  dispose_state(state);
  delete state;
}

}  // namespace

void linux_web_view_attach(GtkWindow* parent, FlView* view) {
  if (parent == nullptr || view == nullptr) return;
  if (g_object_get_data(G_OBJECT(parent), kStateKey) != nullptr) return;
  FlEngine* engine = fl_view_get_engine(view);
  if (engine == nullptr) return;
  auto* state = new WebViewState();
  state->parent = parent;
  state->view = view;
  g_object_add_weak_pointer(G_OBJECT(view),
                            reinterpret_cast<gpointer*>(&state->view));
  state->parent_mapped = gtk_widget_get_mapped(GTK_WIDGET(parent));
  GdkWindow* parent_gdk = gtk_widget_get_window(GTK_WIDGET(parent));
  state->parent_iconified = parent_gdk != nullptr &&
      (gdk_window_get_state(parent_gdk) & GDK_WINDOW_STATE_ICONIFIED) != 0;
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  state->channel = fl_method_channel_new(fl_engine_get_binary_messenger(engine),
                                         kChannelName, FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(state->channel, method_call_cb, state,
                                            nullptr);
  g_signal_connect(parent, "configure-event", G_CALLBACK(parent_configure_cb), state);
  g_signal_connect(parent, "window-state-event", G_CALLBACK(parent_state_cb), state);
  g_signal_connect(parent, "map-event", G_CALLBACK(parent_map_cb), state);
  g_signal_connect(parent, "unmap-event", G_CALLBACK(parent_unmap_cb), state);
  g_signal_connect(parent, "destroy", G_CALLBACK(owner_destroyed_cb), state);
  g_signal_connect(view, "size-allocate", G_CALLBACK(view_size_allocate_cb), state);
  g_signal_connect(view, "map", G_CALLBACK(view_map_cb), state);
  g_signal_connect(view, "unmap", G_CALLBACK(view_unmap_cb), state);
  g_signal_connect(view, "destroy", G_CALLBACK(owner_destroyed_cb), state);
  g_object_set_data_full(G_OBJECT(parent), kStateKey, state, state_free);
}
