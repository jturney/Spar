// The GTK 4 and WebKitGTK 6.0 API SparHostGTK uses, with the casts and responses Swift can't
// write directly: GObject's type-checking cast macros, and building a scheme response.

#ifndef SPAR_CGTK_SHIM_H
#define SPAR_CGTK_SHIM_H

#include <gtk/gtk.h>
#include <glib-unix.h>
#include <pthread.h>
#include <signal.h>
#include <libsoup/soup.h>
#include <webkit/webkit.h>

// The tray item of a MenuBarExtra: a StatusNotifierItem over D-Bus.
#include "statusnotifier.h"


/// Connects a signal handler, as the g_signal_connect macro does.
static inline gulong spar_signal_connect(
    gpointer instance, const char *signal, GCallback handler, gpointer data) {
    return g_signal_connect_data(instance, signal, handler, data, NULL, (GConnectFlags)0);
}

// Everything below takes and returns plain pointers, so Swift never depends on whether a GObject
// type imports as a struct or as an opaque pointer.

/// The URI of a request of the app:// scheme.
static inline const char *spar_request_uri(gpointer request) {
    return webkit_uri_scheme_request_get_uri(WEBKIT_URI_SCHEME_REQUEST(request));
}

/// The web view that made a request of the app:// scheme.
static inline gpointer spar_request_web_view(gpointer request) {
    return webkit_uri_scheme_request_get_web_view(WEBKIT_URI_SCHEME_REQUEST(request));
}

/// Answers a request of the app:// scheme with a status, headers and a body.
static inline void spar_finish_request(
    gpointer request, int status, const char *const *names, const char *const *values,
    int count, const void *body, gsize length) {
    GBytes *bytes = g_bytes_new(body, length);
    GInputStream *stream = g_memory_input_stream_new_from_bytes(bytes);
    WebKitURISchemeResponse *response = webkit_uri_scheme_response_new(stream, (gint64)length);
    webkit_uri_scheme_response_set_status(response, (guint)status, NULL);
    SoupMessageHeaders *headers = soup_message_headers_new(SOUP_MESSAGE_HEADERS_RESPONSE);
    for (int index = 0; index < count; index++) {
        soup_message_headers_append(headers, names[index], values[index]);
        if (g_ascii_strcasecmp(names[index], "Content-Type") == 0) {
            webkit_uri_scheme_response_set_content_type(response, values[index]);
        }
    }
    webkit_uri_scheme_response_set_http_headers(response, headers);
    webkit_uri_scheme_request_finish_with_response(WEBKIT_URI_SCHEME_REQUEST(request), response);
    g_object_unref(response);
    g_object_unref(stream);
    g_bytes_unref(bytes);
}

/// Registers app:// with the default web context, as secure and CORS-enabled, answered by
/// `handler`.
static inline void spar_register_scheme(WebKitURISchemeRequestCallback handler) {
    WebKitWebContext *context = webkit_web_context_get_default();
    webkit_web_context_register_uri_scheme(context, "app", handler, NULL, NULL);
    WebKitSecurityManager *security = webkit_web_context_get_security_manager(context);
    webkit_security_manager_register_uri_scheme_as_secure(security, "app");
    webkit_security_manager_register_uri_scheme_as_cors_enabled(security, "app");
}

/// Finishes a web view the caller owns: the "spar" message handler registered and, in debug
/// builds, the Web Inspector enabled.
static inline gpointer spar_web_view_setup(GtkWidget *widget, gboolean inspectable) {
    g_object_ref_sink(widget);
    WebKitWebView *view = WEBKIT_WEB_VIEW(widget);
    webkit_user_content_manager_register_script_message_handler(
        webkit_web_view_get_user_content_manager(view), "spar", NULL);
    if (inspectable) {
        webkit_settings_set_enable_developer_extras(webkit_web_view_get_settings(view), TRUE);
    }
    return view;
}

/// Makes a web view on the default web context, where app:// is registered, owned by the caller.
static inline gpointer spar_web_view_new(gboolean inspectable) {
    return spar_web_view_setup(webkit_web_view_new(), inspectable);
}

// The web context the windows of a remote window group share. It isn't the default one, so
// app:// isn't registered with it, and a remote page's request for it never reaches the app.
// It's kept as data on the default context, so every copy of this header finds the same one.

static inline WebKitWebContext *spar_remote_context(void) {
    GObject *anchor = G_OBJECT(webkit_web_context_get_default());
    WebKitWebContext *context = g_object_get_data(anchor, "spar-remote-context");
    if (context == NULL) {
        context = webkit_web_context_new();
        g_object_set_data_full(anchor, "spar-remote-context", context, g_object_unref);
    }
    return context;
}

/// Makes a web view for a remote window, owned by the caller, on the remote context.
static inline gpointer spar_remote_web_view_new(gboolean inspectable) {
    GtkWidget *widget = g_object_new(
        WEBKIT_TYPE_WEB_VIEW, "web-context", spar_remote_context(), NULL);
    return spar_web_view_setup(widget, inspectable);
}

/// Whether the web view is on the default web context, where app:// is registered.
static inline gboolean spar_web_view_is_on_default_context(gpointer view) {
    return webkit_web_view_get_context(WEBKIT_WEB_VIEW(view)) == webkit_web_context_get_default();
}

/// The web view's user content manager, whose "script-message-received::spar" signal brings
/// the page's messages.
static inline gpointer spar_web_view_content_manager(gpointer view) {
    return webkit_web_view_get_user_content_manager(WEBKIT_WEB_VIEW(view));
}

static inline void spar_web_view_load(gpointer view, const char *uri) {
    webkit_web_view_load_uri(WEBKIT_WEB_VIEW(view), uri);
}

/// Replaces the scripts run at the start of every load.
static inline void spar_web_view_set_scripts(gpointer view, const char *const *scripts, int count) {
    WebKitUserContentManager *manager = webkit_web_view_get_user_content_manager(WEBKIT_WEB_VIEW(view));
    webkit_user_content_manager_remove_all_scripts(manager);
    for (int index = 0; index < count; index++) {
        WebKitUserScript *script = webkit_user_script_new(
            scripts[index], WEBKIT_USER_CONTENT_INJECT_TOP_FRAME,
            WEBKIT_USER_SCRIPT_INJECT_AT_DOCUMENT_START, NULL, NULL);
        webkit_user_content_manager_add_script(manager, script);
        webkit_user_script_unref(script);
    }
}

/// Runs a script in the page; `callback` gets the result through spar_evaluate_finish.
static inline void spar_evaluate(
    gpointer view, const char *script, GAsyncReadyCallback callback, gpointer data) {
    webkit_web_view_evaluate_javascript(
        WEBKIT_WEB_VIEW(view), script, -1, NULL, NULL, NULL, callback, data);
}

/// A script's result as text, which the caller frees with g_free, or NULL when it threw or was
/// null or undefined.
static inline char *spar_evaluate_finish(gpointer view, gpointer result) {
    JSCValue *value = webkit_web_view_evaluate_javascript_finish(
        WEBKIT_WEB_VIEW(view), G_ASYNC_RESULT(result), NULL);
    if (value == NULL) {
        return NULL;
    }
    char *text = NULL;
    if (!jsc_value_is_undefined(value) && !jsc_value_is_null(value)) {
        text = jsc_value_to_string(value);
    }
    g_object_unref(value);
    return text;
}

/// A message's text, which the caller frees with g_free, or NULL when it isn't a string.
static inline char *spar_js_string(gpointer value) {
    return jsc_value_is_string(JSC_VALUE(value)) ? jsc_value_to_string(JSC_VALUE(value)) : NULL;
}

/// A string property of a message that's an object, which the caller frees with g_free, or NULL.
static inline char *spar_js_string_property(gpointer value, const char *name) {
    if (!jsc_value_is_object(JSC_VALUE(value))) {
        return NULL;
    }
    JSCValue *property = jsc_value_object_get_property(JSC_VALUE(value), name);
    char *text = jsc_value_is_string(property) ? jsc_value_to_string(property) : NULL;
    g_object_unref(property);
    return text;
}

/// The URI a policy decision's navigation is for, or NULL for other decisions.
static inline const char *spar_decision_uri(gpointer decision, int type) {
    if (type != WEBKIT_POLICY_DECISION_TYPE_NAVIGATION_ACTION
        && type != WEBKIT_POLICY_DECISION_TYPE_NEW_WINDOW_ACTION) {
        return NULL;
    }
    WebKitNavigationAction *action = webkit_navigation_policy_decision_get_navigation_action(
        WEBKIT_NAVIGATION_POLICY_DECISION(decision));
    return webkit_uri_request_get_uri(webkit_navigation_action_get_request(action));
}

/// Whether a policy decision is for a navigation in the web view itself, rather than a new
/// window.
static inline gboolean spar_decision_is_navigation(int type) {
    return type == WEBKIT_POLICY_DECISION_TYPE_NAVIGATION_ACTION;
}

/// Whether a policy decision is for a link the user followed to a new window: a click on a link
/// that has a target, or a middle click or a Control click on any link. A script's own window is
/// not one.
static inline gboolean spar_decision_is_link_window(gpointer decision, int type) {
    if (type != WEBKIT_POLICY_DECISION_TYPE_NAVIGATION_ACTION
        && type != WEBKIT_POLICY_DECISION_TYPE_NEW_WINDOW_ACTION) {
        return 0;
    }
    WebKitNavigationAction *action = webkit_navigation_policy_decision_get_navigation_action(
        WEBKIT_NAVIGATION_POLICY_DECISION(decision));
    if (webkit_navigation_action_get_navigation_type(action) != WEBKIT_NAVIGATION_TYPE_LINK_CLICKED) {
        return 0;
    }
    if (type == WEBKIT_POLICY_DECISION_TYPE_NEW_WINDOW_ACTION) {
        return 1;
    }
    return webkit_navigation_action_get_mouse_button(action) == 2
        || (webkit_navigation_action_get_modifiers(action) & GDK_CONTROL_MASK) != 0;
}

/// Whether a navigation action is the user following a link, rather than a script's own window.
static inline gboolean spar_navigation_action_is_link(gpointer action) {
    return webkit_navigation_action_get_navigation_type((WebKitNavigationAction *)action)
        == WEBKIT_NAVIGATION_TYPE_LINK_CLICKED;
}

/// Adds `name/version` to the web view's user agent, as a remote app's web view tells its server
/// it's in a desktop app.
static inline void spar_web_view_add_user_agent(gpointer view, const char *name, const char *version) {
    webkit_settings_set_user_agent_with_application_details(
        webkit_web_view_get_settings(WEBKIT_WEB_VIEW(view)), name, version);
}

/// Lets the page's scripts ask for new windows without a click, so every such request reaches
/// the "decide-policy" signal, which decides it; without this, WebKitGTK drops them unseen.
static inline void spar_web_view_allow_scripted_windows(gpointer view) {
    webkit_settings_set_javascript_can_open_windows_automatically(
        webkit_web_view_get_settings(WEBKIT_WEB_VIEW(view)), TRUE);
}

/// The URI a navigation action asks for, owned by the action.
static inline const char *spar_navigation_action_uri(gpointer action) {
    return webkit_uri_request_get_uri(
        webkit_navigation_action_get_request((WebKitNavigationAction *)action));
}

/// The web view's user agent, owned by the web view.
static inline const char *spar_web_view_user_agent(gpointer view) {
    return webkit_settings_get_user_agent(webkit_web_view_get_settings(WEBKIT_WEB_VIEW(view)));
}

/// Shows HTML in the web view, as a page of its own with no address.
static inline void spar_web_view_load_html(gpointer view, const char *html) {
    webkit_web_view_load_html(WEBKIT_WEB_VIEW(view), html, NULL);
}

/// The page's title, owned by the web view, or NULL.
static inline const char *spar_web_view_title(gpointer view) {
    return webkit_web_view_get_title(WEBKIT_WEB_VIEW(view));
}

/// The address the web view shows, owned by the web view, or NULL.
static inline const char *spar_web_view_uri(gpointer view) {
    return webkit_web_view_get_uri(WEBKIT_WEB_VIEW(view));
}

/// Whether a load failed only because it was cancelled, as a refused navigation or a newer load
/// cancels it.
static inline gboolean spar_error_is_cancellation(gpointer error) {
    return g_error_matches(error, WEBKIT_NETWORK_ERROR, WEBKIT_NETWORK_ERROR_CANCELLED)
        || g_error_matches(
            error, WEBKIT_POLICY_ERROR, WEBKIT_POLICY_ERROR_FRAME_LOAD_INTERRUPTED_BY_POLICY_CHANGE);
}

/// Opens a URI in the user's default app for it, such as their browser. The async variant gives
/// extended error information for sandboxed applications; `done` gets `data` once GIO has
/// answered, and finishes with spar_open_uri_finish.
static inline void spar_open_uri_async(const char *uri, GAsyncReadyCallback done, gpointer data) {
    g_app_info_launch_default_for_uri_async(uri, NULL, NULL, done, data);
}

/// NULL when the URI was opened; otherwise the reason, which the caller frees with g_free.
static inline char *spar_open_uri_finish(gpointer result) {
    GError *error = NULL;
    if (g_app_info_launch_default_for_uri_finish(G_ASYNC_RESULT(result), &error)) {
        return NULL;
    }
    char *message = g_strdup(error && error->message ? error->message : "the launch failed");
    if (error) {
        g_error_free(error);
    }
    return message;
}

/// Allows or refuses a policy decision.
static inline void spar_decide(gpointer decision, gboolean allow) {
    if (allow) {
        webkit_policy_decision_use(WEBKIT_POLICY_DECISION(decision));
    } else {
        webkit_policy_decision_ignore(WEBKIT_POLICY_DECISION(decision));
    }
}

/// A GtkApplication's window, or a plain window when there's no application.
static inline gpointer spar_window_new(gpointer application) {
    return application ? gtk_application_window_new(GTK_APPLICATION(application)) : gtk_window_new();
}

/// Shows `child` as the window's content, titled and sized, and presents the window.
static inline void spar_window_show(
    gpointer window, gpointer child, const char *title, int width, int height) {
    gtk_window_set_title(GTK_WINDOW(window), title);
    gtk_window_set_default_size(GTK_WINDOW(window), width, height);
    gtk_window_set_child(GTK_WINDOW(window), GTK_WIDGET(child));
    gtk_window_present(GTK_WINDOW(window));
}

static inline void spar_window_destroy(gpointer window) {
    gtk_window_destroy(GTK_WINDOW(window));
}

static inline void spar_window_present(gpointer window) { gtk_window_present(GTK_WINDOW(window)); }

static inline void spar_window_set_title(gpointer window, const char *title) {
    gtk_window_set_title(GTK_WINDOW(window), title);
}

static inline const char *spar_window_title(gpointer window) {
    return gtk_window_get_title(GTK_WINDOW(window));
}

static inline gboolean spar_window_is_active(gpointer window) {
    return gtk_window_is_active(GTK_WINDOW(window));
}

static inline gboolean spar_window_is_maximized(gpointer window) {
    return gtk_window_is_maximized(GTK_WINDOW(window));
}

static inline void spar_window_maximize(gpointer window) { gtk_window_maximize(GTK_WINDOW(window)); }

/// The size the window opens at, which GTK keeps as the window's size while it's not maximized.
static inline void spar_window_default_size(gpointer window, int *width, int *height) {
    gtk_window_get_default_size(GTK_WINDOW(window), width, height);
}

/// How much of the window's height is its own chrome, such as the title bar: what the window is
/// taller than `child` by, or 0 before both have been laid out.
static inline int spar_window_chrome_height(gpointer window, gpointer child) {
    int total = gtk_widget_get_height(GTK_WIDGET(window));
    int inner = gtk_widget_get_height(GTK_WIDGET(child));
    return inner > 0 && total > inner ? total - inner : 0;
}

static inline void spar_window_set_default_size(gpointer window, int width, int height) {
    gtk_window_set_default_size(GTK_WINDOW(window), width, height);
}

/// What a signal does: quit the application, or tell Swift, which quits it in its own time.
typedef struct SparSignal {
    GApplication *application;
    void (*received)(int number);
    int number;
} SparSignal;

static gboolean spar_quit_on_signal(gpointer data) {
    SparSignal *handler = data;
    if (handler->received) {
        handler->received(handler->number);
    } else {
        g_application_quit(handler->application);
    }
    return G_SOURCE_CONTINUE;
}

static inline void spar_handle_signal(GApplication *application, int number, void (*received)(int)) {
    SparSignal *handler = g_new0(SparSignal, 1);
    handler->application = application;
    handler->received = received;
    handler->number = number;
    g_unix_signal_add_full(G_PRIORITY_DEFAULT, number, spar_quit_on_signal, handler, g_free);
}

/// Runs a GtkApplication whose "activate" signal calls `activate`, and returns its exit status.
/// SIGTERM and SIGINT quit it through its main loop, as a desktop session ending or ^C asks; with
/// `received`, they call it with the signal's number instead, on the main loop.
static inline int spar_application_run(
    const char *identifier, GCallback activate, void (*received)(int number)) {
    GtkApplication *application = gtk_application_new(identifier, G_APPLICATION_DEFAULT_FLAGS);
    g_signal_connect_data(application, "activate", activate, NULL, NULL, (GConnectFlags)0);
    // A process inherits its parent's signal mask, and a launcher may have left these blocked,
    // which would make the app ignore them.
    sigset_t quitting;
    sigemptyset(&quitting);
    sigaddset(&quitting, SIGTERM);
    sigaddset(&quitting, SIGINT);
    sigaddset(&quitting, SIGQUIT);
    pthread_sigmask(SIG_UNBLOCK, &quitting, NULL);
    spar_handle_signal(G_APPLICATION(application), SIGTERM, received);
    spar_handle_signal(G_APPLICATION(application), SIGINT, received);
    int status = g_application_run(G_APPLICATION(application), 0, NULL);
    g_object_unref(application);
    return status;
}

// The cookie store every web view shares: the default network session's.

static inline WebKitCookieManager *spar_cookie_manager(void) {
    return webkit_network_session_get_cookie_manager(webkit_network_session_get_default());
}

/// A session cookie (no expiry) for exactly `host` (no domain attribute), path "/", HttpOnly and
/// SameSite=Strict.
static inline SoupCookie *spar_cookie_new(const char *name, const char *value, const char *host) {
    SoupCookie *cookie = soup_cookie_new(name, value, host, "/", -1);
    soup_cookie_set_http_only(cookie, TRUE);
    soup_cookie_set_same_site_policy(cookie, SOUP_SAME_SITE_POLICY_STRICT);
    return cookie;
}

/// Adds a session cookie to the shared store; `done` gets `data` once it's there, and finishes
/// with spar_cookie_add_finish.
static inline void spar_cookie_add(
    const char *name, const char *value, const char *host, GAsyncReadyCallback done,
    gpointer data) {
    SoupCookie *cookie = spar_cookie_new(name, value, host);
    webkit_cookie_manager_add_cookie(spar_cookie_manager(), cookie, NULL, done, data);
    soup_cookie_free(cookie);
}

static inline gboolean spar_cookie_add_finish(gpointer manager, gpointer result) {
    return webkit_cookie_manager_add_cookie_finish(
        WEBKIT_COOKIE_MANAGER(manager), G_ASYNC_RESULT(result), NULL);
}

/// Removes the cookie named `name` with `value`, for exactly `host` and path "/", from the shared
/// store (libsoup matches a cookie to delete by its value too); `done` gets `data` once it's
/// gone, and finishes with spar_cookie_delete_finish.
static inline void spar_cookie_delete(
    const char *name, const char *value, const char *host, GAsyncReadyCallback done,
    gpointer data) {
    SoupCookie *cookie = spar_cookie_new(name, value, host);
    webkit_cookie_manager_delete_cookie(spar_cookie_manager(), cookie, NULL, done, data);
    soup_cookie_free(cookie);
}

static inline gboolean spar_cookie_delete_finish(gpointer manager, gpointer result) {
    return webkit_cookie_manager_delete_cookie_finish(
        WEBKIT_COOKIE_MANAGER(manager), G_ASYNC_RESULT(result), NULL);
}

/// Asks the shared store for the cookies it would send to `uri`; `done` gets `data`, and
/// finishes with spar_cookies_get_finish.
static inline void spar_cookies_get(const char *uri, GAsyncReadyCallback done, gpointer data) {
    webkit_cookie_manager_get_cookies(spar_cookie_manager(), uri, NULL, done, data);
}

/// The cookies, a line each, as "name=value domain=<domain> httponly=<0|1> session=<0|1>
/// samesite=<0 none|1 lax|2 strict>", which the caller frees with g_free; NULL on failure.
static inline char *spar_cookies_get_finish(gpointer manager, gpointer result) {
    GError *error = NULL;
    GList *cookies = webkit_cookie_manager_get_cookies_finish(
        WEBKIT_COOKIE_MANAGER(manager), G_ASYNC_RESULT(result), &error);
    if (error) {
        g_error_free(error);
        return NULL;
    }
    GString *text = g_string_new(NULL);
    for (GList *each = cookies; each; each = each->next) {
        SoupCookie *cookie = each->data;
        g_string_append_printf(
            text, "%s=%s domain=%s httponly=%d session=%d samesite=%d\n",
            soup_cookie_get_name(cookie), soup_cookie_get_value(cookie),
            soup_cookie_get_domain(cookie), soup_cookie_get_http_only(cookie) ? 1 : 0,
            soup_cookie_get_expires(cookie) == NULL ? 1 : 0,
            (int)soup_cookie_get_same_site_policy(cookie));
    }
    g_list_free_full(cookies, (GDestroyNotify)soup_cookie_free);
    return g_string_free(text, FALSE);
}

/// A load event's name, for tracing: "started", "redirected", "committed" or "finished".
static inline const char *spar_load_event_name(int event) {
    switch (event) {
    case WEBKIT_LOAD_STARTED: return "started";
    case WEBKIT_LOAD_REDIRECTED: return "redirected";
    case WEBKIT_LOAD_COMMITTED: return "committed";
    case WEBKIT_LOAD_FINISHED: return "finished";
    default: return "unknown";
    }
}

/// Why a web process ended, for tracing.
static inline const char *spar_termination_reason(int reason) {
    switch (reason) {
    case WEBKIT_WEB_PROCESS_CRASHED: return "crashed";
    case WEBKIT_WEB_PROCESS_EXCEEDED_MEMORY_LIMIT: return "exceeded its memory limit";
    case WEBKIT_WEB_PROCESS_TERMINATED_BY_API: return "terminated by the API";
    default: return "unknown";
    }
}

/// A GError's message.
static inline const char *spar_error_message(gpointer error) {
    return error ? ((GError *)error)->message : "";
}

// Menus: a GMenu model, actions on the application, and accelerators.

static inline gpointer spar_menu_new(void) { return g_menu_new(); }

static inline void spar_menu_remove_all(gpointer menu) { g_menu_remove_all(G_MENU(menu)); }

static inline void spar_menu_append(gpointer menu, const char *label, const char *action) {
    g_menu_append(G_MENU(menu), label, action);
}

static inline void spar_menu_append_section(gpointer menu, gpointer section) {
    g_menu_append_section(G_MENU(menu), NULL, G_MENU_MODEL(section));
}

static inline void spar_menu_append_submenu(gpointer menu, const char *label, gpointer submenu) {
    g_menu_append_submenu(G_MENU(menu), label, G_MENU_MODEL(submenu));
}

static inline void spar_object_unref(gpointer object) { g_object_unref(object); }

/// A new action named `name`; a stateful one carries a checkmark, on or off.
static inline gpointer spar_action_new(const char *name, gboolean stateful, gboolean on) {
    return stateful ? g_simple_action_new_stateful(name, NULL, g_variant_new_boolean(on))
                    : g_simple_action_new(name, NULL);
}

static inline void spar_action_set_enabled(gpointer action, gboolean enabled) {
    g_simple_action_set_enabled(G_SIMPLE_ACTION(action), enabled);
}

static inline void spar_application_add_action(gpointer application, gpointer action) {
    g_action_map_add_action(G_ACTION_MAP(application), G_ACTION(action));
}

static inline void spar_application_remove_action(gpointer application, const char *name) {
    g_action_map_remove_action(G_ACTION_MAP(application), name);
}

/// Sets an action's accelerator, such as "<Control>s", or none when `accelerator` is NULL.
static inline void spar_application_set_accelerator(
    gpointer application, const char *detailed_action, const char *accelerator) {
    const char *accelerators[] = {accelerator, NULL};
    gtk_application_set_accels_for_action(
        GTK_APPLICATION(application), detailed_action, accelerators);
}

static inline void spar_application_set_menubar(gpointer application, gpointer model) {
    gtk_application_set_menubar(GTK_APPLICATION(application), G_MENU_MODEL(model));
}

/// The name GTK gives the key that types a character, such as "s" or "bracketleft".
static inline const char *spar_key_name(guint32 character) {
    return gdk_keyval_name(gdk_unicode_to_keyval(character));
}

static inline gpointer spar_application_new(const char *identifier) {
    return gtk_application_new(identifier, G_APPLICATION_DEFAULT_FLAGS);
}

/// Registers an application that isn't running yet, as tests need before using its actions.
static inline gboolean spar_application_register(gpointer application) {
    return g_application_register(G_APPLICATION(application), NULL, NULL);
}

/// Names the app for GLib: `name` for people, in dialogs and recent files, and `program` as the
/// program name, which recent files record as the command that opens them and X11 as the
/// window class. GApplication would take the program name from argv, which the host doesn't
/// pass it. GLib allows naming once per process, so later calls do nothing.
static inline void spar_set_application_name(const char *name, const char *program) {
    static gboolean named = FALSE;
    if (!named) {
        if (!g_get_prgname()) {
            g_set_prgname(program);
        }
        g_set_application_name(name);
        named = TRUE;
    }
}

static inline void spar_application_quit(gpointer application) {
    g_application_quit(G_APPLICATION(application));
}

/// Quits the process's default application, the one spar_application_run made, for a signal
/// that arrives before the app has activated.
static inline void spar_default_application_quit(void) {
    GApplication *application = g_application_get_default();
    if (application) {
        g_application_quit(application);
    }
}

/// Keeps the application running when its last window goes, until spar_application_quit; the
/// app then quits in its own time.
static inline void spar_application_hold(gpointer application) {
    g_application_hold(G_APPLICATION(application));
}

static inline gpointer spar_application_active_window(gpointer application) {
    return gtk_application_get_active_window(GTK_APPLICATION(application));
}

static inline void spar_window_close(gpointer window) { gtk_window_close(GTK_WINDOW(window)); }

/// Shows the application's menu bar in the window, when it's an application window.
static inline void spar_window_show_menubar(gpointer window) {
    if (GTK_IS_APPLICATION_WINDOW(window)) {
        gtk_application_window_set_show_menubar(GTK_APPLICATION_WINDOW(window), TRUE);
    }
}

// MARK: File dialogs

/// A modal file dialog that allows the files whose names end in one of `suffixes`, under a
/// filter named `filter_name`, or any file when there are none, and suggests `initial_name`
/// when saving.
static inline gpointer spar_file_dialog_new(
    const char *const *suffixes, int count, const char *filter_name, const char *initial_name) {
    GtkFileDialog *dialog = gtk_file_dialog_new();
    gtk_file_dialog_set_modal(dialog, TRUE);
    if (count > 0) {
        GtkFileFilter *filter = gtk_file_filter_new();
        gtk_file_filter_set_name(filter, filter_name);
        for (int i = 0; i < count; i++) {
            gtk_file_filter_add_suffix(filter, suffixes[i]);
        }
        GListStore *filters = g_list_store_new(GTK_TYPE_FILE_FILTER);
        g_list_store_append(filters, filter);
        gtk_file_dialog_set_filters(dialog, G_LIST_MODEL(filters));
        gtk_file_dialog_set_default_filter(dialog, filter);
        g_object_unref(filters);
        g_object_unref(filter);
    }
    if (initial_name && *initial_name) {
        gtk_file_dialog_set_initial_name(dialog, initial_name);
    }
    return dialog;
}

/// What a file dialog asks for.
enum { SPAR_DIALOG_OPEN = 0, SPAR_DIALOG_OPEN_MULTIPLE = 1, SPAR_DIALOG_SAVE = 2 };

/// Shows the dialog over `parent`; `done` is a GAsyncReadyCallback, called with `data`.
static inline void spar_file_dialog_show(
    gpointer dialog, gpointer parent, int kind, GCallback done, gpointer data) {
    GtkWindow *window = parent ? GTK_WINDOW(parent) : NULL;
    GAsyncReadyCallback callback = (GAsyncReadyCallback)done;
    switch (kind) {
    case SPAR_DIALOG_OPEN_MULTIPLE:
        gtk_file_dialog_open_multiple(GTK_FILE_DIALOG(dialog), window, NULL, callback, data);
        break;
    case SPAR_DIALOG_SAVE:
        gtk_file_dialog_save(GTK_FILE_DIALOG(dialog), window, NULL, callback, data);
        break;
    default:
        gtk_file_dialog_open(GTK_FILE_DIALOG(dialog), window, NULL, callback, data);
        break;
    }
}

/// The paths the user chose, NULL-terminated, or NULL when they cancelled; free with
/// g_strfreev.
static inline char **spar_file_dialog_finish(gpointer dialog, gpointer result, int kind) {
    GError *error = NULL;
    GPtrArray *paths = g_ptr_array_new();
    if (kind == SPAR_DIALOG_OPEN_MULTIPLE) {
        GListModel *files =
            gtk_file_dialog_open_multiple_finish(GTK_FILE_DIALOG(dialog), result, &error);
        if (files) {
            for (guint i = 0; i < g_list_model_get_n_items(files); i++) {
                GFile *file = g_list_model_get_item(files, i);
                char *path = g_file_get_path(file);
                if (path) {
                    g_ptr_array_add(paths, path);
                }
                g_object_unref(file);
            }
            g_object_unref(files);
        }
    } else {
        GFile *file = kind == SPAR_DIALOG_SAVE
            ? gtk_file_dialog_save_finish(GTK_FILE_DIALOG(dialog), result, &error)
            : gtk_file_dialog_open_finish(GTK_FILE_DIALOG(dialog), result, &error);
        if (file) {
            char *path = g_file_get_path(file);
            if (path) {
                g_ptr_array_add(paths, path);
            }
            g_object_unref(file);
        }
    }
    if (error) {
        g_error_free(error);
    }
    if (paths->len == 0) {
        g_ptr_array_free(paths, TRUE);
        return NULL;
    }
    g_ptr_array_add(paths, NULL);
    return (char **)g_ptr_array_free(paths, FALSE);
}

static inline int spar_strv_length(char **strings) { return strings ? (int)g_strv_length(strings) : 0; }

static inline void spar_strv_free(char **strings) { g_strfreev(strings); }

static inline void spar_show_about(gpointer parent, const char *name) {
    gtk_show_about_dialog(parent ? GTK_WINDOW(parent) : NULL, "program-name", name, NULL);
}

/// Runs a WebKit editing command, such as "Cut" or "Undo", in the page.
static inline void spar_web_view_edit(gpointer view, const char *command) {
    webkit_web_view_execute_editing_command(WEBKIT_WEB_VIEW(view), command);
}

// For tests: reading the menu model and the application's actions.

static inline int spar_menu_model_count(gpointer model) {
    return g_menu_model_get_n_items(G_MENU_MODEL(model));
}

/// An item's string attribute, such as "label" or "action", which the caller frees, or NULL.
static inline char *spar_menu_model_string(gpointer model, int index, const char *attribute) {
    char *value = NULL;
    if (!g_menu_model_get_item_attribute(G_MENU_MODEL(model), index, attribute, "s", &value)) {
        return NULL;
    }
    return value;
}

/// An item's "submenu" or "section" link, which the caller unrefs, or NULL.
static inline gpointer spar_menu_model_link(gpointer model, int index, const char *link) {
    return g_menu_model_get_item_link(G_MENU_MODEL(model), index, link);
}

static gpointer spar_find_popover_menu_bar(GtkWidget *widget) {
    if (GTK_IS_POPOVER_MENU_BAR(widget)) {
        return widget;
    }
    for (GtkWidget *child = gtk_widget_get_first_child(widget); child;
         child = gtk_widget_get_next_sibling(child)) {
        gpointer found = spar_find_popover_menu_bar(child);
        if (found) {
            return found;
        }
    }
    return NULL;
}

/// The menu model of the menu bar the window shows, or NULL when it shows none. An application
/// window's model holds the application's menu bar as a section.
static inline gpointer spar_window_shown_menubar(gpointer window) {
    gpointer bar = spar_find_popover_menu_bar(GTK_WIDGET(window));
    return bar ? gtk_popover_menu_bar_get_menu_model(GTK_POPOVER_MENU_BAR(bar)) : NULL;
}

static inline gpointer spar_application_menubar(gpointer application) {
    return gtk_application_get_menubar(GTK_APPLICATION(application));
}

static inline gboolean spar_application_action_enabled(gpointer application, const char *name) {
    return g_action_group_get_action_enabled(G_ACTION_GROUP(application), name);
}

/// Whether a stateful action's checkmark is on.
static inline gboolean spar_application_action_on(gpointer application, const char *name) {
    GVariant *state = g_action_group_get_action_state(G_ACTION_GROUP(application), name);
    if (state == NULL) {
        return FALSE;
    }
    gboolean on = g_variant_get_boolean(state);
    g_variant_unref(state);
    return on;
}

static inline void spar_application_activate_action(gpointer application, const char *name) {
    g_action_group_activate_action(G_ACTION_GROUP(application), name, NULL);
}

/// An action's first accelerator, which the caller frees, or NULL.
static inline char *spar_application_accelerator(gpointer application, const char *detailed_action) {
    char **accelerators = gtk_application_get_accels_for_action(
        GTK_APPLICATION(application), detailed_action);
    char *first = accelerators && accelerators[0] ? g_strdup(accelerators[0]) : NULL;
    g_strfreev(accelerators);
    return first;
}

// MARK: For tests: GTK's own file chooser, which a file dialog shows when there's no portal

G_GNUC_BEGIN_IGNORE_DEPRECATIONS

/// The file chooser window that's showing, if any.
static inline gpointer spar_test_file_chooser(void) {
    GList *windows = gtk_window_list_toplevels();
    gpointer found = NULL;
    for (GList *each = windows; each; each = each->next) {
        if (GTK_IS_FILE_CHOOSER(each->data) && gtk_widget_get_visible(GTK_WIDGET(each->data))) {
            found = each->data;
            break;
        }
    }
    g_list_free(windows);
    return found;
}

/// The chooser's filter's name, or NULL; free with g_free.
static inline char *spar_test_chooser_filter_name(gpointer chooser) {
    GtkFileFilter *filter = gtk_file_chooser_get_filter(GTK_FILE_CHOOSER(chooser));
    const char *name = filter ? gtk_file_filter_get_name(filter) : NULL;
    return name ? g_strdup(name) : NULL;
}

/// The name typed in a save chooser; free with g_free.
static inline char *spar_test_chooser_current_name(gpointer chooser) {
    return gtk_file_chooser_get_current_name(GTK_FILE_CHOOSER(chooser));
}

/// Selects a file, which the chooser does once it has listed the file's folder.
static inline void spar_test_chooser_select(gpointer chooser, const char *path) {
    GFile *file = g_file_new_for_path(path);
    gtk_file_chooser_set_file(GTK_FILE_CHOOSER(chooser), file, NULL);
    g_object_unref(file);
}

/// Sets a save chooser's folder and name.
static inline void spar_test_chooser_save_as(gpointer chooser, const char *folder, const char *name) {
    GFile *directory = g_file_new_for_path(folder);
    gtk_file_chooser_set_current_folder(GTK_FILE_CHOOSER(chooser), directory, NULL);
    gtk_file_chooser_set_current_name(GTK_FILE_CHOOSER(chooser), name);
    g_object_unref(directory);
}

/// The path the chooser would answer with now, or NULL; free with g_free.
static inline char *spar_test_chooser_path(gpointer chooser) {
    GFile *file = gtk_file_chooser_get_file(GTK_FILE_CHOOSER(chooser));
    if (!file) {
        return NULL;
    }
    char *path = g_file_get_path(file);
    g_object_unref(file);
    return path;
}

/// Answers the chooser, as its Open or Save button would, or its Cancel button.
static inline void spar_test_chooser_respond(gpointer chooser, gboolean accept) {
    gtk_dialog_response(GTK_DIALOG(chooser), accept ? GTK_RESPONSE_ACCEPT : GTK_RESPONSE_CANCEL);
}

G_GNUC_END_IGNORE_DEPRECATIONS

#endif
