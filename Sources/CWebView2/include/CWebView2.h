// The Windows host's reach into Win32 and WebView2, as plain C for Swift: windows, the message
// loop, and a WebView2 page. Only webview2.c includes WebView2.h; everything here takes and
// returns plain pointers and UTF-8 strings, so Swift never imports the SDK's header.

#ifndef SPAR_CWEBVIEW2_H
#define SPAR_CWEBVIEW2_H

#ifdef _WIN32

#include <stddef.h>
#include <stdint.h>

// MARK: Loading WebView2

/// Loads WebView2Loader.dll from the first of `paths` that has it, and readies COM on this
/// thread. Returns 1 when the loader is ready; otherwise `spar_wv2_error` says why.
int spar_wv2_load(const char *const *paths, int count);

/// Why the last call failed, in English, or an empty string.
const char *spar_wv2_error(void);

// MARK: Pages

/// What a page tells Swift. `context` is passed back to each.
typedef struct spar_wv2_callbacks {
    void *context;
    /// The web view is ready, or couldn't be made (`hresult` says why).
    void (*ready)(void *context, int ok, int32_t hresult);
    /// A request for an app:// URL; answer it with `spar_wv2_request_finish`.
    void (*request)(void *context, void *request);
    /// A message the page posted: `text` when it posted a string, and its JSON either way.
    void (*message)(void *context, const char *text, const char *json);
    /// Whether the page may navigate to `uri`; 0 cancels the navigation.
    int (*allows)(void *context, const char *uri);
    /// The browser or renderer process failed, of the given kind.
    void (*process_failed)(void *context, int32_t kind);
    /// The document's title changed. Optional.
    void (*title)(void *context, const char *title);
    /// A navigation failed, with WebView2's error status; a cancelled one isn't reported.
    /// Optional.
    void (*navigation_failed)(void *context, int32_t status);
    /// The page asked for a new window, for `uri`; no window opens. Optional: without it,
    /// `allows` hears of the request.
    void (*new_window)(void *context, const char *uri);
    /// The user opened `uri` in a new window with a click or a key on a link; no window opens.
    /// Optional: without it, `new_window` hears of the request, as of any other.
    void (*link_window)(void *context, const char *uri);
    /// A navigation ended, whether it succeeded, was cancelled or failed, with WebView2's error
    /// status (0 for a success). Optional.
    void (*navigation_ended)(void *context, int ok, int32_t status);
} spar_wv2_callbacks;

/// Makes a page in a window: a WebView2 controller filling the window's client area, with the
/// app:// scheme served through `callbacks.request`. The page loads nothing until
/// `spar_wv2_navigate`. `user_data` is the folder WebView2 keeps its profile in; the first
/// page's folder is the process's.
void *spar_wv2_page_new(void *window, const char *user_data, const spar_wv2_callbacks *callbacks);

/// Makes a page in a window as `spar_wv2_page_new` does, but in the environment for a server's
/// pages: a profile of its own, in the folder `user_data` names (the first such page's is the
/// process's), shared by every such page and by none of the app's own, with no app:// scheme
/// registered, served or filtered.
void *spar_wv2_remote_page_new(
    void *window, const char *user_data, const spar_wv2_callbacks *callbacks);

/// Which environment the page is in: 0 for the app's own pages, 1 for a server's.
int spar_wv2_page_role(void *page);

/// The folder the page's environment keeps its profile in, which the caller frees with
/// `spar_free`; NULL when its environment isn't started.
char *spar_wv2_page_user_data(void *page);

/// The id of the page's WebView2 browser process, which owns the lists its `<select>` elements
/// open; 0 until the page is ready.
uint32_t spar_wv2_browser_process(void *page);

/// Loads `url` in the page, now or once it's ready. Returns WebView2's HRESULT for starting the
/// navigation, 0 when it's only deferred.
int32_t spar_wv2_navigate(void *page, const char *url);

/// Shows HTML in the page, as a document of its own, now or once it's ready. Returns
/// WebView2's HRESULT for starting the navigation, 0 when it's only deferred.
int32_t spar_wv2_navigate_to_string(void *page, const char *html);

/// Adds `token` to the end of the page's user agent, now or once it's ready.
void spar_wv2_add_user_agent(void *page, const char *token);

/// Sets a session cookie named `name` for exactly `host` (no domain attribute) and path "/",
/// HttpOnly and SameSite=Strict, in the profile the page shares with every page of its
/// user-data folder. Before the web view is ready, it's set as soon as it is, before the page's
/// first navigation.
void spar_wv2_set_cookie(void *page, const char *name, const char *value, const char *host);

/// Removes the cookie named `name` for exactly `host` and path "/" from the page's profile.
void spar_wv2_delete_cookie(void *page, const char *name, const char *host);

/// Hands `done` the cookies the page's profile would send to `uri`, a line each, as
/// "name=value domain=<domain> httponly=<0|1> session=<0|1> samesite=<0 none|1 lax|2 strict>",
/// or NULL when they couldn't be read.
void spar_wv2_cookies(
    void *page, const char *uri, void (*done)(void *context, const char *text), void *context);

/// Replaces the scripts run at the start of every document, in order.
void spar_wv2_set_scripts(void *page, const char *const *scripts, int count);

/// Runs a script; `done` gets its result as JSON, or NULL when it failed.
void spar_wv2_evaluate(
    void *page, const char *script, void (*done)(void *context, const char *json), void *context);

/// Calls a DevTools protocol method; `done` gets its JSON result, or NULL when it failed.
void spar_wv2_devtools(
    void *page, const char *method, const char *parameters,
    void (*done)(void *context, const char *json), void *context);

/// The address of the page's current document, which the caller frees with `spar_free`, or
/// NULL before the web view is ready.
char *spar_wv2_source(void *page);

/// Fits the web view to its window's client area.
void spar_wv2_fit(void *page);

/// Gives the web view the keyboard focus.
void spar_wv2_focus(void *page);

/// Closes the web view; the page calls nothing back after this, and frees itself.
void spar_wv2_close(void *page);

// MARK: app:// requests

/// The requested URL.
const char *spar_wv2_request_uri(void *request);

/// Answers a request and frees it.
void spar_wv2_request_finish(
    void *request, int status, const char *const *names, const char *const *values, int count,
    const void *body, size_t length);

// MARK: Windows

/// What a window tells Swift: each message, which Swift handles by setting `*handled` and
/// returning its result, or leaves to Windows.
typedef intptr_t (*spar_win_procedure)(
    void *context, void *window, uint32_t message, uintptr_t wparam, intptr_t lparam,
    int *handled);

/// How many pixels a point is on the primary display: 1 at 100% scaling, 1.5 at 150%.
double spar_win_scale(void);

/// Whether the process is aware of each monitor's DPI, as every window it makes is.
int spar_win_is_dpi_aware(void);

/// A top-level window, not yet shown, of the given outer size in pixels; `x` and `y` of
/// INT32_MIN let Windows place it. The process is made DPI-aware first, if it isn't yet.
void *spar_win_new(
    const char *title, int x, int y, int width, int height, spar_win_procedure procedure,
    void *context);

void spar_win_show(void *window, int maximized);
/// Gives the window a dark title bar when the system's apps are dark, and a light one when
/// they're light; called when the window opens and when the theme changes.
void spar_win_follow_theme(void *window);
void spar_win_destroy(void *window);
/// Asks the window to close, as its close button does.
void spar_win_close(void *window);
void spar_win_set_title(void *window, const char *title);
/// The window's title; free with `spar_free`.
char *spar_win_title(void *window);
void spar_win_focus(void *window);
int spar_win_is_active(void *window);

/// Where the window is when restored, and whether it's maximized.
void spar_win_placement(void *window, int *x, int *y, int *width, int *height, int *maximized);
void spar_win_set_placement(void *window, int x, int y, int width, int height, int maximized);

// The messages Swift handles, by number.
enum {
    SPAR_WM_SIZE = 0x0005,
    SPAR_WM_ACTIVATE = 0x0006,
    SPAR_WM_SETFOCUS = 0x0007,
    SPAR_WM_CLOSE = 0x0010,
    SPAR_WM_DESTROY = 0x0002,
    SPAR_WM_SETTINGCHANGE = 0x001A,
    SPAR_WM_QUERYENDSESSION = 0x0011,
    SPAR_WM_ENDSESSION = 0x0016,
};

/// Sends a window a message and returns its result, as Windows or another app would; for tests.
intptr_t spar_win_send(void *window, uint32_t message, uintptr_t wparam, intptr_t lparam);

/// Posts a window a message, which the message loop delivers, as Windows does; for tests.
void spar_win_post(void *window, uint32_t message, uintptr_t wparam, intptr_t lparam);

// MARK: Window geometry

/// The window's outer rectangle in screen pixels. Returns 1, or 0 when the window is gone.
int spar_win_bounds(void *window, int *x, int *y, int *width, int *height);

/// The size of the window's client area in pixels.
void spar_win_client_size(void *window, int *width, int *height);

/// Whether the window is shown, as `IsWindowVisible` says.
int spar_win_is_visible(void *window);

/// How many pixels a point is on the monitor the window is on.
double spar_win_scale_of(void *window);

// MARK: Notification area icons

// The messages and notifications of a tray icon, by number.
enum {
    /// The message a tray icon sends its window, which carries the notification in the low word of
    /// `lparam` and the icon's id in the high word (`NOTIFYICON_VERSION_4`).
    SPAR_WM_TRAY = 0x8001,
    /// The user selected the icon with the mouse.
    SPAR_NIN_SELECT = 0x0400,
    /// The user selected the icon with the keyboard.
    SPAR_NIN_KEYSELECT = 0x0401,
};

/// A hidden top-level window to own tray icons and receive their messages and the shell's
/// broadcasts; it takes `procedure` as a window made with `spar_win_new` does. It's top-level, not
/// message-only, because a message-only window doesn't hear broadcasts. NULL when Windows
/// couldn't make it.
void *spar_tray_window_new(spar_win_procedure procedure, void *context);

/// The number of the message the shell broadcasts when its taskbar is created again, as after
/// Explorer restarts, which loses every icon.
uint32_t spar_tray_created_message(void);

/// Puts an icon in the notification area: `window` hears `SPAR_WM_TRAY` for it, under `id`, and
/// `tip` is its tooltip. Returns 1, or 0 when the shell refused, which it does while Explorer
/// isn't running; `spar_wv2_error` says why.
int spar_tray_add(void *window, uint32_t id, const char *tip, void *icon);

/// Changes the icon and tooltip of an icon already in the notification area. Returns 1, or 0 when
/// the shell refused.
int spar_tray_modify(void *window, uint32_t id, const char *tip, void *icon);

/// Takes the icon out of the notification area.
void spar_tray_remove(void *window, uint32_t id);

/// Where the icon is on the screen, in pixels. Returns 1, or 0 when the shell can't say, as when
/// the icon is hidden in the overflow area.
int spar_tray_rect(void *window, uint32_t id, int *left, int *top, int *right, int *bottom);

/// Whether the mouse cursor is inside a rectangle of screen pixels.
int spar_cursor_in_rect(int left, int top, int right, int bottom);

// MARK: Icons

/// How many pixels square a notification area icon is at the system's scale.
int spar_icon_size(void);

/// Makes a template icon from PNG data: the picture is scaled to fit `size` pixels square, keeping
/// its proportions and centered on a transparent canvas, and each pixel keeps its alpha and takes
/// one color, black when `light` is nonzero (a light taskbar) and white otherwise. Returns NULL
/// when it can't, and `spar_wv2_error` says why. Free with `spar_icon_destroy`.
void *spar_icon_from_png(const void *bytes, size_t length, int size, int light);

/// Whether the taskbar is light, from `SystemUsesLightTheme`; a missing value means dark.
int spar_taskbar_is_light(void);

/// Copies a `size` by `size` icon's color bitmap into `bgra` (`size * size * 4` bytes, top-down,
/// premultiplied). Returns 1, or 0 when it can't.
int spar_icon_read(void *icon, int size, unsigned char *bgra);

/// The system's default application icon, which the caller doesn't free.
void *spar_icon_default(void);

/// Frees an icon `spar_icon_from_png` made.
void spar_icon_destroy(void *icon);

// MARK: Popups

/// A popup window with a thin border and no title bar, hidden, with no taskbar button, above
/// other windows. It takes `procedure` as a window made with `spar_win_new` does. NULL when Windows
/// couldn't make it.
void *spar_popup_new(spar_win_procedure procedure, void *context);

/// Gives the popup the client size `width` by `height` points, at the scale of the monitor the
/// icon rectangle is on, and puts it beside that rectangle: above it when the rectangle is in
/// the lower half of the monitor's work area, below it otherwise, centered on it and kept inside
/// the work area, which the popup's size is limited to as well. Shows it when `show` is not 0.
void spar_popup_place(
    void *window, int left, int top, int right, int bottom, double width, double height, int show);

/// Hides the popup.
void spar_popup_hide(void *window);

/// Whether `window` is the popup, is owned by it (a list, menu or dialog it opened), or, when
/// `process` isn't 0, belongs to the process `process`, such as the WebView2 browser process.
/// Activating such a window doesn't take the user away from the popup.
int spar_popup_owns(void *popup, void *window, uint32_t process);

/// The window the user is working in now, or NULL.
void *spar_foreground_window(void);

/// This process's id.
uint32_t spar_process_id(void);

/// For tests: a window owned by `owner`, as a list or dialog the owner opened is.
void *spar_test_owned_window(void *owner);

// MARK: The About box

/// Shows the app's About box over `window`.
void spar_win_about(void *window, const char *name);

// MARK: File dialogs

/// Asks for files to open (`save` 0) or where to save (`save` 1), in the system's dialog over
/// `owner`, which runs until the user answers. `suffixes` are the file name extensions allowed,
/// under `filter_name`, or any file when there are none; `initial_name` is the name a save
/// dialog suggests. Returns how many paths the user chose, putting them in `*paths` (free with
/// `spar_free_strings`), 0 when they cancelled, and -1 when the dialog couldn't show.
int spar_file_dialog(
    void *owner, int save, int multiple, const char *const *suffixes, int count,
    const char *filter_name, const char *initial_name, char ***paths);

void spar_free_strings(char **strings, int count);

/// For tests: answers the next file dialog this process shows, from a thread of its own, as a
/// user would: it types `path` into the dialog's focused name box and presses Open or Save, or
/// presses Cancel when `path` is NULL.
void spar_test_answer_file_dialog(const char *path);

// MARK: Single instance

typedef void (*spar_instance_callback)(void *context);

/// Takes the app's per-session mutex, named from `identifier`. Returns 1 for the first instance,
/// 0 when another process of the same identity in this session holds it.
int spar_instance_claim(const char *identifier);

/// Makes the message-only window a later launch finds, whose arrival message calls `callback` on
/// the thread that pumps messages. Returns 1 on success.
int spar_instance_listen(const char *identifier, spar_instance_callback callback, void *context);

/// Tells the first instance to come forward, waiting up to `milliseconds` for its window to
/// exist, and lets it take the foreground. Returns 1 when the message was posted.
int spar_instance_activate(const char *identifier, uint32_t milliseconds);

/// Restores `window` if it's minimized and takes the foreground with it.
void spar_win_bring_forward(void *window);

// MARK: The message loop

/// Waits until `handle` is signalled or a message arrives, or `milliseconds` pass. Returns 0
/// for the handle, 1 for a message, 2 when the time ran out.
int spar_win_wait(void *handle, uint32_t milliseconds);

/// Handles every waiting message. Returns 0, or 1 once WM_QUIT arrives, with its exit code.
int spar_win_pump(int *exit_code);

/// Ends the loop with `code`.
void spar_win_quit(int code);

/// For diagnostics: this thread's COM apartment type (APTTYPE: 0 STA, 1 MTA, 2 neutral, 3 main
/// STA), or -1 when COM isn't started on it, and whether it's the process's first thread.
int spar_win_apartment(void);
int spar_win_is_first_thread(void);

// MARK: Strings

void spar_free(void *pointer);

#endif
#endif
