// WebView2 and Win32 for the Windows host, behind the plain C API in CWebView2.h.
//
// WebView2 is a COM API: the host calls it through its interfaces' vtables, and it calls the host
// back through COM objects the host implements. Here those are one generic handler object for
// every event and completion, the environment options, and the app:// scheme's registration.
// Everything runs on the thread that made the page, which pumps its messages.

#ifdef _WIN32

#include "CWebView2.h"

#include <windows.h>
#include <dwmapi.h>
#include <math.h>
#include <objbase.h>
#include <shellapi.h>
#include <shellscalingapi.h>
#include <shlwapi.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <wincodec.h>

#include "WebView2.h"

// Every Windows app that links this target gets an 8 MB main-thread stack instead of the 1 MB
// default, which a debug build of a deep screen overflows (0xC00000FD); macOS and Linux main
// threads have 8 MB. The runtime is main-actor, so the executable's stack reserve is what bounds
// it. The directive travels in this object's .drectve section, so no app sets a flag itself.
// scripts/check-stack.ps1 checks the result.
#pragma comment(linker, "/STACK:8388608")

// The WebView2 version this SDK targets, as WebView2EnvironmentOptions.h (C++ only) defines it.
// scripts/fetch-webview2.ps1 pins the SDK; update this with it.
#define SPAR_TARGET_BROWSER_VERSION L"156.0.4314.35"

// MARK: Strings and errors

static char spar_error_text[512];

static void set_error(const char *format, long code) {
    snprintf(spar_error_text, sizeof spar_error_text, format, code);
}

const char *spar_wv2_error(void) { return spar_error_text; }

/// A UTF-16 copy of a UTF-8 string; free with free().
static WCHAR *wide(const char *text) {
    if (!text) {
        text = "";
    }
    int length = MultiByteToWideChar(CP_UTF8, 0, text, -1, NULL, 0);
    WCHAR *result = malloc(sizeof(WCHAR) * (length > 0 ? length : 1));
    if (length <= 0 || !MultiByteToWideChar(CP_UTF8, 0, text, -1, result, length)) {
        result[0] = 0;
    }
    return result;
}

/// A UTF-8 copy of a UTF-16 string, or NULL; free with free().
static char *narrow(const WCHAR *text) {
    if (!text) {
        return NULL;
    }
    int length = WideCharToMultiByte(CP_UTF8, 0, text, -1, NULL, 0, NULL, NULL);
    char *result = malloc(length > 0 ? length : 1);
    if (length <= 0 || !WideCharToMultiByte(CP_UTF8, 0, text, -1, result, length, NULL, NULL)) {
        result[0] = 0;
    }
    return result;
}

/// A CoTaskMemAlloc copy, as COM getters hand out strings.
static WCHAR *task_copy(const WCHAR *text) {
    size_t size = (wcslen(text) + 1) * sizeof(WCHAR);
    WCHAR *copy = CoTaskMemAlloc(size);
    if (copy) {
        memcpy(copy, text, size);
    }
    return copy;
}

void spar_free(void *pointer) { free(pointer); }

// MARK: Handlers

// One COM object for every WebView2 event handler and completion handler: each has IUnknown's
// three methods and an Invoke, which for events takes (sender, args) and for completions takes
// (HRESULT, result). The object answers QueryInterface for IUnknown and the one interface it
// was made as.

typedef HRESULT (*EventFunction)(void *data, void *sender, void *args);
typedef HRESULT (*DoneFunction)(void *data, HRESULT result, void *value);

typedef struct Handler {
    const void *lpVtbl;
    LONG references;
    IID iid;
    EventFunction event;
    DoneFunction done;
    void *data;
    void (*release_data)(void *data);
} Handler;

static HRESULT STDMETHODCALLTYPE handler_query(Handler *self, REFIID iid, void **object) {
    if (IsEqualIID(iid, &IID_IUnknown) || IsEqualIID(iid, &self->iid)) {
        InterlockedIncrement(&self->references);
        *object = self;
        return S_OK;
    }
    *object = NULL;
    return E_NOINTERFACE;
}

static ULONG STDMETHODCALLTYPE handler_add_ref(Handler *self) {
    return InterlockedIncrement(&self->references);
}

static ULONG STDMETHODCALLTYPE handler_release(Handler *self) {
    LONG left = InterlockedDecrement(&self->references);
    if (left == 0) {
        if (self->release_data) {
            self->release_data(self->data);
        }
        free(self);
    }
    return left;
}

static HRESULT STDMETHODCALLTYPE handler_event(Handler *self, void *sender, void *args) {
    return self->event(self->data, sender, args);
}

static HRESULT STDMETHODCALLTYPE handler_done(Handler *self, HRESULT result, void *value) {
    return self->done(self->data, result, value);
}

static const struct {
    HRESULT(STDMETHODCALLTYPE *QueryInterface)(Handler *, REFIID, void **);
    ULONG(STDMETHODCALLTYPE *AddRef)(Handler *);
    ULONG(STDMETHODCALLTYPE *Release)(Handler *);
    HRESULT(STDMETHODCALLTYPE *Invoke)(Handler *, void *, void *);
} event_vtable = {handler_query, handler_add_ref, handler_release, handler_event};

static const struct {
    HRESULT(STDMETHODCALLTYPE *QueryInterface)(Handler *, REFIID, void **);
    ULONG(STDMETHODCALLTYPE *AddRef)(Handler *);
    ULONG(STDMETHODCALLTYPE *Release)(Handler *);
    HRESULT(STDMETHODCALLTYPE *Invoke)(Handler *, HRESULT, void *);
} done_vtable = {handler_query, handler_add_ref, handler_release, handler_done};

/// A handler with one reference, which the caller releases once WebView2 has its own.
static Handler *handler_new(
    const IID *iid, EventFunction event, DoneFunction done, void *data,
    void (*release_data)(void *)) {
    Handler *handler = calloc(1, sizeof(Handler));
    handler->lpVtbl = event ? (const void *)&event_vtable : (const void *)&done_vtable;
    handler->references = 1;
    handler->iid = *iid;
    handler->event = event;
    handler->done = done;
    handler->data = data;
    handler->release_data = release_data;
    return handler;
}

#define RELEASE(object)                                                                          \
    do {                                                                                         \
        if (object) {                                                                            \
            (object)->lpVtbl->Release(object);                                                   \
            (object) = NULL;                                                                     \
        }                                                                                        \
    } while (0)

// MARK: The app:// scheme

typedef struct Scheme {
    const ICoreWebView2CustomSchemeRegistrationVtbl *lpVtbl;
    LONG references;
} Scheme;

static HRESULT STDMETHODCALLTYPE scheme_query(
    ICoreWebView2CustomSchemeRegistration *This, REFIID iid, void **object) {
    if (IsEqualIID(iid, &IID_IUnknown) || IsEqualIID(iid, &IID_ICoreWebView2CustomSchemeRegistration)) {
        InterlockedIncrement(&((Scheme *)This)->references);
        *object = This;
        return S_OK;
    }
    *object = NULL;
    return E_NOINTERFACE;
}

static ULONG STDMETHODCALLTYPE scheme_add_ref(ICoreWebView2CustomSchemeRegistration *This) {
    return InterlockedIncrement(&((Scheme *)This)->references);
}

static ULONG STDMETHODCALLTYPE scheme_release(ICoreWebView2CustomSchemeRegistration *This) {
    LONG left = InterlockedDecrement(&((Scheme *)This)->references);
    if (left == 0) {
        free(This);
    }
    return left;
}

static HRESULT STDMETHODCALLTYPE scheme_name(ICoreWebView2CustomSchemeRegistration *This, LPWSTR *name) {
    *name = task_copy(L"app");
    return *name ? S_OK : E_OUTOFMEMORY;
}

static HRESULT STDMETHODCALLTYPE scheme_secure(ICoreWebView2CustomSchemeRegistration *This, BOOL *secure) {
    // A secure context, as https:// is, so the page has the same APIs as on other hosts.
    *secure = TRUE;
    return S_OK;
}

static HRESULT STDMETHODCALLTYPE scheme_set_secure(ICoreWebView2CustomSchemeRegistration *This, BOOL secure) {
    return S_OK;
}

static HRESULT STDMETHODCALLTYPE scheme_origins(
    ICoreWebView2CustomSchemeRegistration *This, UINT32 *count, LPWSTR **origins) {
    // No other origin may reach app://.
    *count = 0;
    *origins = NULL;
    return S_OK;
}

static HRESULT STDMETHODCALLTYPE scheme_set_origins(
    ICoreWebView2CustomSchemeRegistration *This, UINT32 count, LPCWSTR *origins) {
    return S_OK;
}

static HRESULT STDMETHODCALLTYPE scheme_authority(ICoreWebView2CustomSchemeRegistration *This, BOOL *authority) {
    // app://spar/...: "spar" is the host, so the page's origin is app://spar.
    *authority = TRUE;
    return S_OK;
}

static HRESULT STDMETHODCALLTYPE scheme_set_authority(ICoreWebView2CustomSchemeRegistration *This, BOOL authority) {
    return S_OK;
}

static const ICoreWebView2CustomSchemeRegistrationVtbl scheme_vtable = {
    .QueryInterface = scheme_query,
    .AddRef = scheme_add_ref,
    .Release = scheme_release,
    .get_SchemeName = scheme_name,
    .get_TreatAsSecure = scheme_secure,
    .put_TreatAsSecure = scheme_set_secure,
    .GetAllowedOrigins = scheme_origins,
    .SetAllowedOrigins = scheme_set_origins,
    .get_HasAuthorityComponent = scheme_authority,
    .put_HasAuthorityComponent = scheme_set_authority,
};

// MARK: Environment options

// The options WebView2's environment is made with: the defaults, the SDK's target version, and
// the app:// scheme. One object answers for both interfaces, through two vtable pointers.

typedef struct Options {
    const ICoreWebView2EnvironmentOptionsVtbl *lpVtbl;
    const ICoreWebView2EnvironmentOptions4Vtbl *lpVtbl4;
    LONG references;
    Scheme *scheme;
} Options;

#define OPTIONS_FROM_4(This) ((Options *)((char *)(This) - offsetof(Options, lpVtbl4)))

static HRESULT options_query_any(Options *options, REFIID iid, void **object) {
    if (IsEqualIID(iid, &IID_IUnknown) || IsEqualIID(iid, &IID_ICoreWebView2EnvironmentOptions)) {
        *object = &options->lpVtbl;
    } else if (IsEqualIID(iid, &IID_ICoreWebView2EnvironmentOptions4) && options->scheme) {
        // Options with no scheme don't answer for the interface that registers one.
        *object = &options->lpVtbl4;
    } else {
        *object = NULL;
        return E_NOINTERFACE;
    }
    InterlockedIncrement(&options->references);
    return S_OK;
}

static ULONG options_release_any(Options *options) {
    LONG left = InterlockedDecrement(&options->references);
    if (left == 0) {
        ICoreWebView2CustomSchemeRegistration *scheme = (ICoreWebView2CustomSchemeRegistration *)options->scheme;
        RELEASE(scheme);
        free(options);
    }
    return left;
}

static HRESULT STDMETHODCALLTYPE options_query(ICoreWebView2EnvironmentOptions *This, REFIID iid, void **object) {
    return options_query_any((Options *)This, iid, object);
}

static ULONG STDMETHODCALLTYPE options_add_ref(ICoreWebView2EnvironmentOptions *This) {
    return InterlockedIncrement(&((Options *)This)->references);
}

static ULONG STDMETHODCALLTYPE options_release(ICoreWebView2EnvironmentOptions *This) {
    return options_release_any((Options *)This);
}

static HRESULT STDMETHODCALLTYPE options_arguments(ICoreWebView2EnvironmentOptions *This, LPWSTR *value) {
    *value = task_copy(L"");
    return *value ? S_OK : E_OUTOFMEMORY;
}

static HRESULT STDMETHODCALLTYPE options_set_string(ICoreWebView2EnvironmentOptions *This, LPCWSTR value) {
    return S_OK;
}

static HRESULT STDMETHODCALLTYPE options_language(ICoreWebView2EnvironmentOptions *This, LPWSTR *value) {
    // Empty: the system's language.
    *value = task_copy(L"");
    return *value ? S_OK : E_OUTOFMEMORY;
}

static HRESULT STDMETHODCALLTYPE options_version(ICoreWebView2EnvironmentOptions *This, LPWSTR *value) {
    *value = task_copy(SPAR_TARGET_BROWSER_VERSION);
    return *value ? S_OK : E_OUTOFMEMORY;
}

static HRESULT STDMETHODCALLTYPE options_single_sign_on(ICoreWebView2EnvironmentOptions *This, BOOL *allow) {
    *allow = FALSE;
    return S_OK;
}

static HRESULT STDMETHODCALLTYPE options_set_single_sign_on(ICoreWebView2EnvironmentOptions *This, BOOL allow) {
    return S_OK;
}

static const ICoreWebView2EnvironmentOptionsVtbl options_vtable = {
    .QueryInterface = options_query,
    .AddRef = options_add_ref,
    .Release = options_release,
    .get_AdditionalBrowserArguments = options_arguments,
    .put_AdditionalBrowserArguments = options_set_string,
    .get_Language = options_language,
    .put_Language = options_set_string,
    .get_TargetCompatibleBrowserVersion = options_version,
    .put_TargetCompatibleBrowserVersion = options_set_string,
    .get_AllowSingleSignOnUsingOSPrimaryAccount = options_single_sign_on,
    .put_AllowSingleSignOnUsingOSPrimaryAccount = options_set_single_sign_on,
};

static HRESULT STDMETHODCALLTYPE options4_query(ICoreWebView2EnvironmentOptions4 *This, REFIID iid, void **object) {
    return options_query_any(OPTIONS_FROM_4(This), iid, object);
}

static ULONG STDMETHODCALLTYPE options4_add_ref(ICoreWebView2EnvironmentOptions4 *This) {
    return InterlockedIncrement(&OPTIONS_FROM_4(This)->references);
}

static ULONG STDMETHODCALLTYPE options4_release(ICoreWebView2EnvironmentOptions4 *This) {
    return options_release_any(OPTIONS_FROM_4(This));
}

static HRESULT STDMETHODCALLTYPE options4_schemes(
    ICoreWebView2EnvironmentOptions4 *This, UINT32 *count, ICoreWebView2CustomSchemeRegistration ***schemes) {
    ICoreWebView2CustomSchemeRegistration **list = CoTaskMemAlloc(sizeof *list);
    if (!list) {
        return E_OUTOFMEMORY;
    }
    list[0] = (ICoreWebView2CustomSchemeRegistration *)OPTIONS_FROM_4(This)->scheme;
    list[0]->lpVtbl->AddRef(list[0]);
    *count = 1;
    *schemes = list;
    return S_OK;
}

static HRESULT STDMETHODCALLTYPE options4_set_schemes(
    ICoreWebView2EnvironmentOptions4 *This, UINT32 count, ICoreWebView2CustomSchemeRegistration **schemes) {
    return S_OK;
}

static const ICoreWebView2EnvironmentOptions4Vtbl options4_vtable = {
    .QueryInterface = options4_query,
    .AddRef = options4_add_ref,
    .Release = options4_release,
    .GetCustomSchemeRegistrations = options4_schemes,
    .SetCustomSchemeRegistrations = options4_set_schemes,
};

/// The options for an environment: with `with_scheme`, the app:// scheme is registered in it; an
/// environment made without registers no custom scheme, so its pages can't reach what the app
/// serves under it.
static Options *options_new(int with_scheme) {
    Options *options = calloc(1, sizeof(Options));
    options->lpVtbl = &options_vtable;
    options->lpVtbl4 = &options4_vtable;
    options->references = 1;
    if (with_scheme) {
        options->scheme = calloc(1, sizeof(Scheme));
        options->scheme->lpVtbl = &scheme_vtable;
        options->scheme->references = 1;
    }
    return options;
}

// MARK: Loading

typedef HRESULT(STDAPICALLTYPE *CreateEnvironment)(
    PCWSTR browser_folder, PCWSTR user_data_folder, ICoreWebView2EnvironmentOptions *options,
    ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler *handler);

static CreateEnvironment create_environment;

/// Makes the process aware of each monitor's DPI, once, before its first window: a window made
/// before then is scaled up by Windows as a bitmap, blurred, and the process sees sizes in
/// pixels only afterwards.
static void become_dpi_aware(void) {
    static int done = 0;
    if (!done) {
        done = 1;
        SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    }
}

int spar_wv2_load(const char *const *paths, int count) {
    if (create_environment) {
        return 1;
    }
    HRESULT result = CoInitializeEx(NULL, COINIT_APARTMENTTHREADED);
    if (result == RPC_E_CHANGED_MODE) {
        set_error(
            "this thread is already in COM's multithreaded apartment (0x%08lx), and WebView2 needs a "
            "single-threaded one",
            (long)result);
        return 0;
    }
    if (FAILED(result)) {
        set_error("COM couldn't start: 0x%08lx", (long)result);
        return 0;
    }
    become_dpi_aware();
    for (int i = 0; i < count; i++) {
        WCHAR *path = wide(paths[i]);
        HMODULE module = LoadLibraryExW(path, NULL, LOAD_WITH_ALTERED_SEARCH_PATH);
        free(path);
        if (module) {
            create_environment = (CreateEnvironment)(void *)GetProcAddress(
                module, "CreateCoreWebView2EnvironmentWithOptions");
            if (create_environment) {
                return 1;
            }
            set_error("WebView2Loader.dll has no CreateCoreWebView2EnvironmentWithOptions (%ld)", 0);
            return 0;
        }
    }
    set_error("WebView2Loader.dll wasn't found (error %ld)", (long)GetLastError());
    return 0;
}

// MARK: Pages

// An environment is a browser profile: its user-data folder, and the web views made in it. The
// app's own pages live in one, where the app:// scheme is registered and served; the pages of a
// server's app live in another, with a folder of its own and no custom scheme, so they share
// their cookies and sign-ins among themselves and reach nothing of the app's.
enum { ENVIRONMENT_LOCAL = 0, ENVIRONMENT_REMOTE = 1, ENVIRONMENT_COUNT = 2 };

struct Page;

typedef struct PageEnvironment {
    ICoreWebView2Environment *environment;
    int starting;
    struct Page *waiting_pages;
    WCHAR *user_data_folder;
} PageEnvironment;

static PageEnvironment environments[ENVIRONMENT_COUNT];

typedef struct Page {
    LONG references;
    int closed;
    int ready;
    int role;
    HWND window;
    spar_wv2_callbacks callbacks;
    ICoreWebView2Controller *controller;
    ICoreWebView2 *view;
    // What to do once the web view is ready.
    char *pending_url;
    char *pending_html;
    char *user_agent_token;
    // The cookie to set before the first navigation, if one was asked for before the web view
    // was ready.
    char *pending_cookie_name;
    char *pending_cookie_value;
    char *pending_cookie_host;
    WCHAR **scripts;
    int script_count;
    // The ids of the scripts added for the current set, and which set that is.
    WCHAR **script_ids;
    int script_id_count;
    unsigned generation;
    // The id of the newest navigation WebView2 let start, so a completion of an older one, which
    // WebView2 reports as aborted when a newer one replaces it, isn't taken for a failure.
    UINT64 latest_navigation;
    // How many navigations were asked for and haven't started yet. WebView2 starts them one at a
    // time and a start can arrive after a newer request was made, so one flag would be cleared by
    // the earlier request's start while the later one is still outstanding. While the count is
    // above zero the navigation a pending one will replace can still end, as aborted, and it is
    // still the latest one WebView2 let start, so that end isn't a failure of what the page was
    // asked to show.
    unsigned pending_navigations;
    struct Page *next_waiting;
} Page;

static void page_retain(Page *page) { InterlockedIncrement(&page->references); }

static void page_release(void *data) {
    Page *page = data;
    if (InterlockedDecrement(&page->references) == 0) {
        free(page->pending_url);
        free(page->pending_html);
        free(page->user_agent_token);
        free(page->pending_cookie_name);
        free(page->pending_cookie_value);
        free(page->pending_cookie_host);
        for (int i = 0; i < page->script_count; i++) {
            free(page->scripts[i]);
        }
        free(page->scripts);
        for (int i = 0; i < page->script_id_count; i++) {
            free(page->script_ids[i]);
        }
        free(page->script_ids);
        free(page);
    }
}

static void create_controller(Page *page);

// Why WebView2's environment didn't start, in words when it's because the WebView2 Runtime
// isn't installed, which the loader reports as a missing file.
static void environment_failed(HRESULT result) {
    if (result == HRESULT_FROM_WIN32(ERROR_FILE_NOT_FOUND)) {
        set_error(
            "the WebView2 Runtime isn't installed; get it from "
            "https://developer.microsoft.com/microsoft-edge/webview2/ (0x%08lx)",
            (long)result);
    } else {
        set_error("WebView2's environment couldn't start: 0x%08lx", (long)result);
    }
}

static HRESULT environment_created(void *data, HRESULT result, void *value) {
    PageEnvironment *shared = data;
    shared->starting = 0;
    if (FAILED(result)) {
        environment_failed(result);
    }
    Page *page = shared->waiting_pages;
    shared->waiting_pages = NULL;
    if (SUCCEEDED(result) && value) {
        shared->environment = value;
        shared->environment->lpVtbl->AddRef(shared->environment);
    }
    while (page) {
        Page *next = page->next_waiting;
        page->next_waiting = NULL;
        if (shared->environment) {
            create_controller(page);
        } else if (!page->closed && page->callbacks.ready) {
            page->callbacks.ready(page->callbacks.context, 0, (int32_t)result);
        }
        page_release(page);
        page = next;
    }
    return S_OK;
}

/// Makes a page in the environment of `role`, starting that environment first if it isn't yet.
static void *page_new(
    int role, void *window, const char *user_data, const spar_wv2_callbacks *callbacks) {
    PageEnvironment *shared = &environments[role];
    Page *page = calloc(1, sizeof(Page));
    page->references = 1;
    page->role = role;
    page->window = window;
    page->callbacks = *callbacks;
    if (shared->environment) {
        create_controller(page);
        return page;
    }
    page_retain(page);
    page->next_waiting = shared->waiting_pages;
    shared->waiting_pages = page;
    if (!shared->starting) {
        shared->starting = 1;
        if (!shared->user_data_folder && user_data) {
            shared->user_data_folder = wide(user_data);
        }
        Options *options = options_new(role == ENVIRONMENT_LOCAL);
        Handler *handler = handler_new(
            &IID_ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler, NULL,
            environment_created, shared, NULL);
        HRESULT result = create_environment
            ? create_environment(
                  NULL, shared->user_data_folder, (ICoreWebView2EnvironmentOptions *)options,
                  (ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler *)handler)
            : E_FAIL;
        handler_release(handler);
        options_release_any(options);
        if (FAILED(result)) {
            environment_created(shared, result, NULL);
        }
    }
    return page;
}

void *spar_wv2_page_new(void *window, const char *user_data, const spar_wv2_callbacks *callbacks) {
    return page_new(ENVIRONMENT_LOCAL, window, user_data, callbacks);
}

void *spar_wv2_remote_page_new(
    void *window, const char *user_data, const spar_wv2_callbacks *callbacks) {
    return page_new(ENVIRONMENT_REMOTE, window, user_data, callbacks);
}

int spar_wv2_page_role(void *raw) { return ((Page *)raw)->role; }

char *spar_wv2_page_user_data(void *raw) {
    Page *page = raw;
    return narrow(environments[page->role].user_data_folder);
}

// MARK: Page events

static HRESULT navigation_starting(void *data, void *sender, void *raw) {
    Page *page = data;
    ICoreWebView2NavigationStartingEventArgs *args = raw;
    LPWSTR uri = NULL;
    if (page->closed || FAILED(args->lpVtbl->get_Uri(args, &uri))) {
        return S_OK;
    }
    char *text = narrow(uri);
    CoTaskMemFree(uri);
    // Each start, allowed or cancelled, answers one request.
    if (page->pending_navigations > 0) {
        page->pending_navigations -= 1;
    }
    if (!page->callbacks.allows || !page->callbacks.allows(page->callbacks.context, text)) {
        args->lpVtbl->put_Cancel(args, TRUE);
    } else {
        UINT64 id = 0;
        if (SUCCEEDED(args->lpVtbl->get_NavigationId(args, &id))) {
            page->latest_navigation = id;
        }
    }
    free(text);
    return S_OK;
}

static HRESULT new_window_requested(void *data, void *sender, void *raw) {
    Page *page = data;
    ICoreWebView2NewWindowRequestedEventArgs *args = raw;
    // Handled with no new window: nothing opens. The page hears of it, to report it or to load
    // it in place.
    args->lpVtbl->put_Handled(args, TRUE);
    BOOL user_initiated = FALSE;
    args->lpVtbl->get_IsUserInitiated(args, &user_initiated);
    LPWSTR uri = NULL;
    if (!page->closed && SUCCEEDED(args->lpVtbl->get_Uri(args, &uri))) {
        char *text = narrow(uri);
        CoTaskMemFree(uri);
        // A click, a middle click, a Ctrl-click or Enter on a link that opens a window.
        if (user_initiated && page->callbacks.link_window) {
            page->callbacks.link_window(page->callbacks.context, text);
        } else if (page->callbacks.new_window) {
            page->callbacks.new_window(page->callbacks.context, text);
        } else if (page->callbacks.allows) {
            page->callbacks.allows(page->callbacks.context, text);
        }
        free(text);
    }
    return S_OK;
}

static HRESULT navigation_completed(void *data, void *sender, void *raw) {
    Page *page = data;
    ICoreWebView2NavigationCompletedEventArgs *args = raw;
    BOOL succeeded = TRUE;
    COREWEBVIEW2_WEB_ERROR_STATUS status = COREWEBVIEW2_WEB_ERROR_STATUS_UNKNOWN;
    if (page->closed || FAILED(args->lpVtbl->get_IsSuccess(args, &succeeded))) {
        return S_OK;
    }
    if (!succeeded) {
        args->lpVtbl->get_WebErrorStatus(args, &status);
    } else {
        // WebView2 doesn't document that every request is followed by a start, so a request that
        // never started mustn't hide failures for good: the latest navigation loading settles it.
        UINT64 finished = 0;
        if (SUCCEEDED(args->lpVtbl->get_NavigationId(args, &finished))
            && finished == page->latest_navigation) {
            page->pending_navigations = 0;
        }
    }
    if (page->callbacks.navigation_ended) {
        page->callbacks.navigation_ended(
            page->callbacks.context, succeeded ? 1 : 0, succeeded ? 0 : (int32_t)status);
    }
    if (!page->callbacks.navigation_failed || succeeded) {
        return S_OK;
    }
    // Navigations were asked for but haven't started: this is the one they will replace ending as
    // aborted, which would show the unreachable page over the page about to load.
    if (page->pending_navigations > 0) {
        return S_OK;
    }
    // A navigation a newer one replaced ends as aborted, not canceled. Taking that for a failure
    // showed the unreachable page, which replaced the newer navigation in turn, and so on for
    // good.
    UINT64 id = 0;
    if (SUCCEEDED(args->lpVtbl->get_NavigationId(args, &id)) && id != page->latest_navigation) {
        return S_OK;
    }
    // A refused navigation, or one a newer load replaced, isn't a failure.
    if (status != COREWEBVIEW2_WEB_ERROR_STATUS_OPERATION_CANCELED) {
        page->callbacks.navigation_failed(page->callbacks.context, (int32_t)status);
    }
    return S_OK;
}

static HRESULT title_changed(void *data, void *sender, void *raw) {
    Page *page = data;
    LPWSTR title = NULL;
    if (page->closed || !page->callbacks.title || !page->view
        || FAILED(page->view->lpVtbl->get_DocumentTitle(page->view, &title))) {
        return S_OK;
    }
    char *text = narrow(title);
    CoTaskMemFree(title);
    page->callbacks.title(page->callbacks.context, text ? text : "");
    free(text);
    return S_OK;
}

/// Adds the page's user-agent token, once its web view is ready.
static void apply_user_agent(Page *page) {
    if (!page->user_agent_token || !page->view) {
        return;
    }
    ICoreWebView2Settings *settings = NULL;
    ICoreWebView2Settings2 *settings2 = NULL;
    if (SUCCEEDED(page->view->lpVtbl->get_Settings(page->view, &settings))
        && SUCCEEDED(settings->lpVtbl->QueryInterface(
            settings, &IID_ICoreWebView2Settings2, (void **)&settings2))) {
        LPWSTR agent = NULL;
        if (SUCCEEDED(settings2->lpVtbl->get_UserAgent(settings2, &agent))) {
            char *current = narrow(agent);
            CoTaskMemFree(agent);
            size_t length = strlen(current ? current : "") + strlen(page->user_agent_token) + 2;
            char *combined = malloc(length);
            snprintf(combined, length, "%s %s", current ? current : "", page->user_agent_token);
            WCHAR *wide_agent = wide(combined);
            settings2->lpVtbl->put_UserAgent(settings2, wide_agent);
            free(wide_agent);
            free(combined);
            free(current);
        }
    }
    RELEASE(settings2);
    RELEASE(settings);
}

static HRESULT message_received(void *data, void *sender, void *raw) {
    Page *page = data;
    ICoreWebView2WebMessageReceivedEventArgs *args = raw;
    if (page->closed || !page->callbacks.message) {
        return S_OK;
    }
    LPWSTR text = NULL;
    LPWSTR json = NULL;
    if (FAILED(args->lpVtbl->TryGetWebMessageAsString(args, &text))) {
        text = NULL;
    }
    args->lpVtbl->get_WebMessageAsJson(args, &json);
    char *text8 = narrow(text);
    char *json8 = narrow(json);
    CoTaskMemFree(text);
    CoTaskMemFree(json);
    page->callbacks.message(page->callbacks.context, text8, json8 ? json8 : "null");
    free(text8);
    free(json8);
    return S_OK;
}

typedef struct Request {
    Page *page;
    ICoreWebView2WebResourceRequestedEventArgs *args;
    ICoreWebView2Deferral *deferral;
    char *uri;
} Request;

static HRESULT resource_requested(void *data, void *sender, void *raw) {
    Page *page = data;
    ICoreWebView2WebResourceRequestedEventArgs *args = raw;
    ICoreWebView2WebResourceRequest *request = NULL;
    LPWSTR uri = NULL;
    if (FAILED(args->lpVtbl->get_Request(args, &request)) || FAILED(request->lpVtbl->get_Uri(request, &uri))) {
        RELEASE(request);
        return S_OK;
    }
    RELEASE(request);
    Request *pending = calloc(1, sizeof(Request));
    pending->page = page;
    page_retain(page);
    pending->args = args;
    args->lpVtbl->AddRef(args);
    pending->uri = narrow(uri);
    CoTaskMemFree(uri);
    if (FAILED(args->lpVtbl->GetDeferral(args, &pending->deferral))) {
        pending->deferral = NULL;
    }
    if (page->closed || !page->callbacks.request) {
        spar_wv2_request_finish(pending, 404, NULL, NULL, 0, NULL, 0);
    } else {
        page->callbacks.request(page->callbacks.context, pending);
    }
    return S_OK;
}

static HRESULT process_failed(void *data, void *sender, void *raw) {
    Page *page = data;
    ICoreWebView2ProcessFailedEventArgs *args = raw;
    COREWEBVIEW2_PROCESS_FAILED_KIND kind;
    if (!page->closed && page->callbacks.process_failed && SUCCEEDED(args->lpVtbl->get_ProcessFailedKind(args, &kind))) {
        page->callbacks.process_failed(page->callbacks.context, (int32_t)kind);
    }
    return S_OK;
}

/// Adds an event handler that holds the page until WebView2 lets it go.
static Handler *page_handler(Page *page, const IID *iid, EventFunction event) {
    page_retain(page);
    return handler_new(iid, event, NULL, page, page_release);
}

static void apply_scripts(Page *page);
static void apply_pending_cookie(Page *page);

static HRESULT controller_created(void *data, HRESULT result, void *value) {
    Page *page = data;
    ICoreWebView2Controller *controller = value;
    if (page->closed) {
        if (SUCCEEDED(result) && controller) {
            controller->lpVtbl->Close(controller);
        }
        return S_OK;
    }
    if (FAILED(result) || !controller) {
        set_error("WebView2 couldn't make a web view: 0x%08lx", (long)result);
        if (page->callbacks.ready) {
            page->callbacks.ready(page->callbacks.context, 0, (int32_t)result);
        }
        return S_OK;
    }
    page->controller = controller;
    controller->lpVtbl->AddRef(controller);
    controller->lpVtbl->get_CoreWebView2(controller, &page->view);
    ICoreWebView2 *view = page->view;

    ICoreWebView2Settings *settings = NULL;
    if (SUCCEEDED(view->lpVtbl->get_Settings(view, &settings))) {
        settings->lpVtbl->put_IsStatusBarEnabled(settings, FALSE);
        settings->lpVtbl->put_IsZoomControlEnabled(settings, FALSE);
#ifdef NDEBUG
        settings->lpVtbl->put_AreDevToolsEnabled(settings, FALSE);
#endif
        /* The page decides which context menu shows: it prevents the default everywhere but on
           editable text, which keeps Edge's editing menu. */
        settings->lpVtbl->put_AreDefaultContextMenusEnabled(settings, TRUE);
        RELEASE(settings);
    }

    EventRegistrationToken token;
    Handler *handler;
    handler = page_handler(page, &IID_ICoreWebView2NavigationStartingEventHandler, navigation_starting);
    view->lpVtbl->add_NavigationStarting(view, (ICoreWebView2NavigationStartingEventHandler *)handler, &token);
    handler_release(handler);
    handler = page_handler(page, &IID_ICoreWebView2NewWindowRequestedEventHandler, new_window_requested);
    view->lpVtbl->add_NewWindowRequested(view, (ICoreWebView2NewWindowRequestedEventHandler *)handler, &token);
    handler_release(handler);
    handler = page_handler(page, &IID_ICoreWebView2WebMessageReceivedEventHandler, message_received);
    view->lpVtbl->add_WebMessageReceived(view, (ICoreWebView2WebMessageReceivedEventHandler *)handler, &token);
    handler_release(handler);
    // Only the app's own pages are answered for app://; a server's pages have no handler and no
    // filter for it, and no scheme registered to ask for.
    if (page->role == ENVIRONMENT_LOCAL) {
        handler = page_handler(page, &IID_ICoreWebView2WebResourceRequestedEventHandler, resource_requested);
        view->lpVtbl->add_WebResourceRequested(view, (ICoreWebView2WebResourceRequestedEventHandler *)handler, &token);
        handler_release(handler);
        view->lpVtbl->AddWebResourceRequestedFilter(view, L"app://*", COREWEBVIEW2_WEB_RESOURCE_CONTEXT_ALL);
    }
    handler = page_handler(page, &IID_ICoreWebView2ProcessFailedEventHandler, process_failed);
    view->lpVtbl->add_ProcessFailed(view, (ICoreWebView2ProcessFailedEventHandler *)handler, &token);
    handler_release(handler);
    handler = page_handler(page, &IID_ICoreWebView2NavigationCompletedEventHandler, navigation_completed);
    view->lpVtbl->add_NavigationCompleted(view, (ICoreWebView2NavigationCompletedEventHandler *)handler, &token);
    handler_release(handler);
    handler = page_handler(page, &IID_ICoreWebView2DocumentTitleChangedEventHandler, title_changed);
    view->lpVtbl->add_DocumentTitleChanged(view, (ICoreWebView2DocumentTitleChangedEventHandler *)handler, &token);
    handler_release(handler);
    apply_user_agent(page);

    spar_wv2_fit(page);
    controller->lpVtbl->put_IsVisible(controller, TRUE);
    page->ready = 1;
    apply_scripts(page);
    // Before the first navigation, so the page's first request carries it.
    apply_pending_cookie(page);
    if (page->pending_url) {
        char *url = page->pending_url;
        page->pending_url = NULL;
        spar_wv2_navigate(page, url);
        free(url);
    }
    if (page->pending_html) {
        char *html = page->pending_html;
        page->pending_html = NULL;
        spar_wv2_navigate_to_string(page, html);
        free(html);
    }
    if (page->callbacks.ready) {
        page->callbacks.ready(page->callbacks.context, 1, 0);
    }
    return S_OK;
}

static void create_controller(Page *page) {
    ICoreWebView2Environment *environment = environments[page->role].environment;
    page_retain(page);
    Handler *handler = handler_new(
        &IID_ICoreWebView2CreateCoreWebView2ControllerCompletedHandler, NULL, controller_created,
        page, page_release);
    HRESULT result = environment->lpVtbl->CreateCoreWebView2Controller(
        environment, page->window, (ICoreWebView2CreateCoreWebView2ControllerCompletedHandler *)handler);
    handler_release(handler);
    if (FAILED(result)) {
        controller_created(page, result, NULL);
    }
}

int32_t spar_wv2_navigate(void *raw, const char *url) {
    Page *page = raw;
    if (page->closed) {
        return 0;
    }
    if (!page->ready) {
        free(page->pending_url);
        page->pending_url = _strdup(url);
        return 0;
    }
    WCHAR *address = wide(url);
    HRESULT result = page->view->lpVtbl->Navigate(page->view, address);
    free(address);
    if (SUCCEEDED(result)) {
        page->pending_navigations += 1;
    }
    return (int32_t)result;
}

int32_t spar_wv2_navigate_to_string(void *raw, const char *html) {
    Page *page = raw;
    if (page->closed) {
        return 0;
    }
    if (!page->ready) {
        free(page->pending_html);
        page->pending_html = _strdup(html);
        return 0;
    }
    WCHAR *text = wide(html);
    HRESULT result = page->view->lpVtbl->NavigateToString(page->view, text);
    free(text);
    if (SUCCEEDED(result)) {
        page->pending_navigations += 1;
    }
    return (int32_t)result;
}

void spar_wv2_add_user_agent(void *raw, const char *token) {
    Page *page = raw;
    if (page->closed) {
        return;
    }
    free(page->user_agent_token);
    page->user_agent_token = _strdup(token);
    if (page->ready) {
        apply_user_agent(page);
    }
}

// MARK: Cookies

/// The cookie manager of the page's profile, which the caller releases, or NULL.
static ICoreWebView2CookieManager *cookie_manager(Page *page) {
    ICoreWebView2_2 *view2 = NULL;
    ICoreWebView2CookieManager *manager = NULL;
    if (page->view
        && SUCCEEDED(page->view->lpVtbl->QueryInterface(page->view, &IID_ICoreWebView2_2, (void **)&view2))) {
        if (FAILED(view2->lpVtbl->get_CookieManager(view2, &manager))) {
            manager = NULL;
        }
    }
    RELEASE(view2);
    return manager;
}

static void add_cookie(Page *page, const char *name, const char *value, const char *host) {
    ICoreWebView2CookieManager *manager = cookie_manager(page);
    if (!manager) {
        return;
    }
    WCHAR *wide_name = wide(name);
    WCHAR *wide_value = wide(value);
    WCHAR *wide_host = wide(host);
    ICoreWebView2Cookie *cookie = NULL;
    // A cookie is a session cookie, with no expiry, unless it's given one.
    if (SUCCEEDED(manager->lpVtbl->CreateCookie(manager, wide_name, wide_value, wide_host, L"/", &cookie))) {
        cookie->lpVtbl->put_IsHttpOnly(cookie, TRUE);
        cookie->lpVtbl->put_SameSite(cookie, COREWEBVIEW2_COOKIE_SAME_SITE_KIND_STRICT);
        manager->lpVtbl->AddOrUpdateCookie(manager, cookie);
    }
    RELEASE(cookie);
    free(wide_name);
    free(wide_value);
    free(wide_host);
    RELEASE(manager);
}

static void clear_pending_cookie(Page *page) {
    free(page->pending_cookie_name);
    free(page->pending_cookie_value);
    free(page->pending_cookie_host);
    page->pending_cookie_name = NULL;
    page->pending_cookie_value = NULL;
    page->pending_cookie_host = NULL;
}

static void apply_pending_cookie(Page *page) {
    if (page->pending_cookie_name) {
        add_cookie(page, page->pending_cookie_name, page->pending_cookie_value, page->pending_cookie_host);
        clear_pending_cookie(page);
    }
}

void spar_wv2_set_cookie(void *raw, const char *name, const char *value, const char *host) {
    Page *page = raw;
    if (page->closed) {
        return;
    }
    if (!page->ready) {
        clear_pending_cookie(page);
        page->pending_cookie_name = _strdup(name);
        page->pending_cookie_value = _strdup(value);
        page->pending_cookie_host = _strdup(host);
        return;
    }
    add_cookie(page, name, value, host);
}

void spar_wv2_delete_cookie(void *raw, const char *name, const char *host) {
    Page *page = raw;
    if (page->closed) {
        return;
    }
    if (!page->ready) {
        clear_pending_cookie(page);
        return;
    }
    ICoreWebView2CookieManager *manager = cookie_manager(page);
    if (!manager) {
        return;
    }
    WCHAR *wide_name = wide(name);
    WCHAR *wide_host = wide(host);
    manager->lpVtbl->DeleteCookiesWithDomainAndPath(manager, wide_name, wide_host, L"/");
    free(wide_name);
    free(wide_host);
    RELEASE(manager);
}

typedef struct CookieListing {
    Page *page;
    void (*done)(void *context, const char *text);
    void *context;
} CookieListing;

static void cookie_listing_release(void *data) {
    CookieListing *listing = data;
    page_release(listing->page);
    free(listing);
}

/// Appends `text` to a growing buffer.
static void append(char **buffer, size_t *length, const char *text) {
    size_t more = strlen(text);
    *buffer = realloc(*buffer, *length + more + 1);
    memcpy(*buffer + *length, text, more + 1);
    *length += more;
}

static HRESULT cookies_listed(void *data, HRESULT result, void *value) {
    CookieListing *listing = data;
    ICoreWebView2CookieList *list = value;
    if (FAILED(result) || !list) {
        listing->done(listing->context, NULL);
        return S_OK;
    }
    char *text = calloc(1, 1);
    size_t length = 0;
    UINT count = 0;
    list->lpVtbl->get_Count(list, &count);
    for (UINT i = 0; i < count; i++) {
        ICoreWebView2Cookie *cookie = NULL;
        if (FAILED(list->lpVtbl->GetValueAtIndex(list, i, &cookie)) || !cookie) {
            continue;
        }
        LPWSTR name = NULL;
        LPWSTR cookie_value = NULL;
        LPWSTR domain = NULL;
        BOOL http_only = FALSE;
        BOOL session = FALSE;
        COREWEBVIEW2_COOKIE_SAME_SITE_KIND same_site = COREWEBVIEW2_COOKIE_SAME_SITE_KIND_NONE;
        cookie->lpVtbl->get_Name(cookie, &name);
        cookie->lpVtbl->get_Value(cookie, &cookie_value);
        cookie->lpVtbl->get_Domain(cookie, &domain);
        cookie->lpVtbl->get_IsHttpOnly(cookie, &http_only);
        cookie->lpVtbl->get_IsSession(cookie, &session);
        cookie->lpVtbl->get_SameSite(cookie, &same_site);
        char *name8 = narrow(name);
        char *value8 = narrow(cookie_value);
        char *domain8 = narrow(domain);
        char line[64];
        append(&text, &length, name8 ? name8 : "");
        append(&text, &length, "=");
        append(&text, &length, value8 ? value8 : "");
        append(&text, &length, " domain=");
        append(&text, &length, domain8 ? domain8 : "");
        snprintf(
            line, sizeof line, " httponly=%d session=%d samesite=%d\n", http_only ? 1 : 0,
            session ? 1 : 0, (int)same_site);
        append(&text, &length, line);
        free(name8);
        free(value8);
        free(domain8);
        CoTaskMemFree(name);
        CoTaskMemFree(cookie_value);
        CoTaskMemFree(domain);
        RELEASE(cookie);
    }
    listing->done(listing->context, text);
    free(text);
    return S_OK;
}

void spar_wv2_cookies(
    void *raw, const char *uri, void (*done)(void *context, const char *text), void *context) {
    Page *page = raw;
    ICoreWebView2CookieManager *manager = page->closed || !page->ready ? NULL : cookie_manager(page);
    if (!manager) {
        done(context, NULL);
        return;
    }
    CookieListing *listing = calloc(1, sizeof(CookieListing));
    listing->page = page;
    page_retain(page);
    listing->done = done;
    listing->context = context;
    Handler *handler = handler_new(
        &IID_ICoreWebView2GetCookiesCompletedHandler, NULL, cookies_listed, listing,
        cookie_listing_release);
    WCHAR *address = wide(uri);
    HRESULT result = manager->lpVtbl->GetCookies(
        manager, address, (ICoreWebView2GetCookiesCompletedHandler *)handler);
    free(address);
    if (FAILED(result)) {
        cookies_listed(listing, result, NULL);
    }
    handler_release(handler);
    RELEASE(manager);
}

// MARK: Scripts

typedef struct ScriptAdded {
    Page *page;
    unsigned generation;
} ScriptAdded;

static void script_added_release(void *data) {
    ScriptAdded *added = data;
    page_release(added->page);
    free(added);
}

static HRESULT script_added(void *data, HRESULT result, void *value) {
    ScriptAdded *added = data;
    Page *page = added->page;
    LPCWSTR id = value;
    if (FAILED(result) || !id) {
        return S_OK;
    }
    if (page->closed || added->generation != page->generation) {
        // A later set replaced this one while it was being added.
        if (page->view) {
            page->view->lpVtbl->RemoveScriptToExecuteOnDocumentCreated(page->view, id);
        }
        return S_OK;
    }
    page->script_ids = realloc(page->script_ids, sizeof(WCHAR *) * (page->script_id_count + 1));
    page->script_ids[page->script_id_count++] = _wcsdup(id);
    return S_OK;
}

static void apply_scripts(Page *page) {
    for (int i = 0; i < page->script_id_count; i++) {
        page->view->lpVtbl->RemoveScriptToExecuteOnDocumentCreated(page->view, page->script_ids[i]);
        free(page->script_ids[i]);
    }
    page->script_id_count = 0;
    page->generation++;
    for (int i = 0; i < page->script_count; i++) {
        ScriptAdded *added = calloc(1, sizeof(ScriptAdded));
        added->page = page;
        added->generation = page->generation;
        page_retain(page);
        Handler *handler = handler_new(
            &IID_ICoreWebView2AddScriptToExecuteOnDocumentCreatedCompletedHandler, NULL,
            script_added, added, script_added_release);
        page->view->lpVtbl->AddScriptToExecuteOnDocumentCreated(
            page->view, page->scripts[i],
            (ICoreWebView2AddScriptToExecuteOnDocumentCreatedCompletedHandler *)handler);
        handler_release(handler);
    }
}

void spar_wv2_set_scripts(void *raw, const char *const *scripts, int count) {
    Page *page = raw;
    if (page->closed) {
        return;
    }
    for (int i = 0; i < page->script_count; i++) {
        free(page->scripts[i]);
    }
    free(page->scripts);
    page->scripts = calloc(count > 0 ? count : 1, sizeof(WCHAR *));
    page->script_count = count;
    for (int i = 0; i < count; i++) {
        page->scripts[i] = wide(scripts[i]);
    }
    if (page->ready) {
        apply_scripts(page);
    }
}

// MARK: Running scripts and DevTools methods

typedef struct Evaluation {
    Page *page;
    void (*done)(void *context, const char *json);
    void *context;
} Evaluation;

static void evaluation_release(void *data) {
    Evaluation *evaluation = data;
    page_release(evaluation->page);
    free(evaluation);
}

static HRESULT evaluated(void *data, HRESULT result, void *value) {
    Evaluation *evaluation = data;
    char *json = SUCCEEDED(result) ? narrow(value) : NULL;
    evaluation->done(evaluation->context, json);
    free(json);
    return S_OK;
}

static Evaluation *evaluation_new(Page *page, void (*done)(void *, const char *), void *context) {
    Evaluation *evaluation = calloc(1, sizeof(Evaluation));
    evaluation->page = page;
    page_retain(page);
    evaluation->done = done;
    evaluation->context = context;
    return evaluation;
}

void spar_wv2_evaluate(void *raw, const char *script, void (*done)(void *, const char *), void *context) {
    Page *page = raw;
    if (page->closed || !page->ready) {
        done(context, NULL);
        return;
    }
    Handler *handler = handler_new(
        &IID_ICoreWebView2ExecuteScriptCompletedHandler, NULL, evaluated,
        evaluation_new(page, done, context), evaluation_release);
    WCHAR *text = wide(script);
    HRESULT result = page->view->lpVtbl->ExecuteScript(
        page->view, text, (ICoreWebView2ExecuteScriptCompletedHandler *)handler);
    free(text);
    if (FAILED(result)) {
        evaluated(handler->data, result, NULL);
    }
    handler_release(handler);
}

char *spar_wv2_source(void *raw) {
    Page *page = raw;
    if (page->closed || !page->ready || !page->view) {
        return NULL;
    }
    LPWSTR source = NULL;
    if (FAILED(page->view->lpVtbl->get_Source(page->view, &source))) {
        return NULL;
    }
    char *text = narrow(source);
    CoTaskMemFree(source);
    return text;
}

void spar_wv2_devtools(
    void *raw, const char *method, const char *parameters, void (*done)(void *, const char *),
    void *context) {
    Page *page = raw;
    if (page->closed || !page->ready) {
        done(context, NULL);
        return;
    }
    Handler *handler = handler_new(
        &IID_ICoreWebView2CallDevToolsProtocolMethodCompletedHandler, NULL, evaluated,
        evaluation_new(page, done, context), evaluation_release);
    WCHAR *name = wide(method);
    WCHAR *json = wide(parameters);
    HRESULT result = page->view->lpVtbl->CallDevToolsProtocolMethod(
        page->view, name, json, (ICoreWebView2CallDevToolsProtocolMethodCompletedHandler *)handler);
    free(name);
    free(json);
    if (FAILED(result)) {
        evaluated(handler->data, result, NULL);
    }
    handler_release(handler);
}

// MARK: Layout, focus and closing

void spar_wv2_fit(void *raw) {
    Page *page = raw;
    if (page->controller) {
        RECT bounds;
        GetClientRect(page->window, &bounds);
        page->controller->lpVtbl->put_Bounds(page->controller, bounds);
    }
}

void spar_wv2_focus(void *raw) {
    Page *page = raw;
    if (page->controller) {
        page->controller->lpVtbl->MoveFocus(page->controller, COREWEBVIEW2_MOVE_FOCUS_REASON_PROGRAMMATIC);
    }
}

uint32_t spar_wv2_browser_process(void *raw) {
    Page *page = raw;
    UINT32 process = 0;
    if (page->view && SUCCEEDED(page->view->lpVtbl->get_BrowserProcessId(page->view, &process))) {
        return process;
    }
    return 0;
}

void spar_wv2_close(void *raw) {
    Page *page = raw;
    if (page->closed) {
        return;
    }
    page->closed = 1;
    if (page->controller) {
        page->controller->lpVtbl->Close(page->controller);
    }
    RELEASE(page->view);
    RELEASE(page->controller);
    page_release(page);
}

// MARK: app:// requests

const char *spar_wv2_request_uri(void *raw) { return ((Request *)raw)->uri; }

static const WCHAR *reason_phrase(int status) {
    switch (status) {
    case 200: return L"OK";
    case 204: return L"No Content";
    case 403: return L"Forbidden";
    case 404: return L"Not Found";
    case 500: return L"Internal Server Error";
    default: return L"";
    }
}

void spar_wv2_request_finish(
    void *raw, int status, const char *const *names, const char *const *values, int count,
    const void *body, size_t length) {
    Request *request = raw;
    Page *page = request->page;
    ICoreWebView2Environment *environment = environments[page->role].environment;
    if (environment && !page->closed) {
        size_t size = 1;
        for (int i = 0; i < count; i++) {
            size += strlen(names[i]) + strlen(values[i]) + 4;
        }
        char *headers = calloc(size, 1);
        size_t at = 0;
        for (int i = 0; i < count; i++) {
            size_t name = strlen(names[i]);
            size_t value = strlen(values[i]);
            memcpy(headers + at, names[i], name);
            at += name;
            memcpy(headers + at, ": ", 2);
            at += 2;
            memcpy(headers + at, values[i], value);
            at += value;
            memcpy(headers + at, "\r\n", 2);
            at += 2;
        }
        WCHAR *wide_headers = wide(headers);
        free(headers);
        IStream *stream = SHCreateMemStream(body, (UINT)length);
        ICoreWebView2WebResourceResponse *response = NULL;
        if (SUCCEEDED(environment->lpVtbl->CreateWebResourceResponse(
                environment, stream, status, reason_phrase(status), wide_headers, &response))) {
            request->args->lpVtbl->put_Response(request->args, response);
        }
        RELEASE(response);
        RELEASE(stream);
        free(wide_headers);
    }
    if (request->deferral) {
        request->deferral->lpVtbl->Complete(request->deferral);
    }
    RELEASE(request->deferral);
    RELEASE(request->args);
    page_release(page);
    free(request->uri);
    free(request);
}

// MARK: Windows

typedef struct WindowContext {
    spar_win_procedure procedure;
    void *context;
} WindowContext;

static LRESULT CALLBACK window_procedure(HWND window, UINT message, WPARAM wparam, LPARAM lparam) {
    if (message == WM_NCCREATE) {
        CREATESTRUCTW *create = (CREATESTRUCTW *)lparam;
        SetWindowLongPtrW(window, GWLP_USERDATA, (LONG_PTR)create->lpCreateParams);
    }
    WindowContext *context = (WindowContext *)GetWindowLongPtrW(window, GWLP_USERDATA);
    LRESULT result = 0;
    int handled = 0;
    if (context && context->procedure) {
        result = context->procedure(context->context, window, message, wparam, lparam, &handled);
    }
    if (message == WM_NCDESTROY) {
        SetWindowLongPtrW(window, GWLP_USERDATA, 0);
        free(context);
    }
    return handled ? result : DefWindowProcW(window, message, wparam, lparam);
}

static const WCHAR *window_class(void) {
    static ATOM registered;
    if (!registered) {
        WNDCLASSEXW description = {0};
        description.cbSize = sizeof description;
        description.style = CS_HREDRAW | CS_VREDRAW;
        description.lpfnWndProc = window_procedure;
        description.hInstance = GetModuleHandleW(NULL);
        // The app's icon, which scripts/package-windows.ps1 embeds in the executable as icon
        // resource 1; an executable without one gets Windows' default.
        description.hIcon = LoadImageW(
            description.hInstance, MAKEINTRESOURCEW(1), IMAGE_ICON, GetSystemMetrics(SM_CXICON),
            GetSystemMetrics(SM_CYICON), LR_DEFAULTCOLOR);
        description.hIconSm = LoadImageW(
            description.hInstance, MAKEINTRESOURCEW(1), IMAGE_ICON, GetSystemMetrics(SM_CXSMICON),
            GetSystemMetrics(SM_CYSMICON), LR_DEFAULTCOLOR);
        description.hCursor = LoadCursorW(NULL, (LPCWSTR)IDC_ARROW);
        description.hbrBackground = (HBRUSH)(COLOR_WINDOW + 1);
        description.lpszClassName = L"SparWindow";
        registered = RegisterClassExW(&description);
    }
    return L"SparWindow";
}

double spar_win_scale(void) {
    become_dpi_aware();
    return GetDpiForSystem() / 96.0;
}

int spar_win_is_dpi_aware(void) {
    return AreDpiAwarenessContextsEqual(
        GetThreadDpiAwarenessContext(), DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
}

void *spar_win_new(
    const char *title, int x, int y, int width, int height, spar_win_procedure procedure,
    void *context) {
    become_dpi_aware();
    WindowContext *window_context = calloc(1, sizeof(WindowContext));
    window_context->procedure = procedure;
    window_context->context = context;
    WCHAR *text = wide(title);
    HWND window = CreateWindowExW(
        0, window_class(), text, WS_OVERLAPPEDWINDOW, x == INT32_MIN ? CW_USEDEFAULT : x,
        x == INT32_MIN ? CW_USEDEFAULT : y, width, height, NULL, NULL, GetModuleHandleW(NULL),
        window_context);
    free(text);
    if (!window) {
        set_error("Windows couldn't make a window (error %ld)", (long)GetLastError());
        free(window_context);
    }
    return window;
}

void spar_win_show(void *window, int maximized) {
    ShowWindow(window, maximized ? SW_SHOWMAXIMIZED : SW_SHOWNORMAL);
    UpdateWindow(window);
}

void spar_win_follow_theme(void *window) {
    DWORD light = 1;
    DWORD size = sizeof light;
    RegGetValueW(
        HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
        L"AppsUseLightTheme", RRF_RT_REG_DWORD, NULL, &light, &size);
    BOOL dark = light == 0;
    // DWMWA_USE_IMMERSIVE_DARK_MODE, 20 since Windows 10 20H1.
    DwmSetWindowAttribute(window, 20, &dark, sizeof dark);
}

void spar_win_destroy(void *window) { DestroyWindow(window); }

void spar_win_close(void *window) { SendMessageW(window, WM_CLOSE, 0, 0); }

intptr_t spar_win_send(void *window, uint32_t message, uintptr_t wparam, intptr_t lparam) {
    return (intptr_t)SendMessageW(window, message, (WPARAM)wparam, (LPARAM)lparam);
}

void spar_win_post(void *window, uint32_t message, uintptr_t wparam, intptr_t lparam) {
    PostMessageW(window, message, (WPARAM)wparam, (LPARAM)lparam);
}

void spar_win_set_title(void *window, const char *title) {
    WCHAR *text = wide(title);
    SetWindowTextW(window, text);
    free(text);
}

char *spar_win_title(void *window) {
    int length = GetWindowTextLengthW(window);
    WCHAR *text = calloc(length + 1, sizeof(WCHAR));
    GetWindowTextW(window, text, length + 1);
    char *result = narrow(text);
    free(text);
    return result;
}

void spar_win_focus(void *window) {
    SetForegroundWindow(window);
    SetFocus(window);
}

int spar_win_is_active(void *window) { return GetActiveWindow() == window; }

void spar_win_placement(void *window, int *x, int *y, int *width, int *height, int *maximized) {
    WINDOWPLACEMENT placement = {0};
    placement.length = sizeof placement;
    GetWindowPlacement(window, &placement);
    *x = placement.rcNormalPosition.left;
    *y = placement.rcNormalPosition.top;
    *width = placement.rcNormalPosition.right - placement.rcNormalPosition.left;
    *height = placement.rcNormalPosition.bottom - placement.rcNormalPosition.top;
    *maximized = placement.showCmd == SW_SHOWMAXIMIZED || IsZoomed(window);
}

void spar_win_set_placement(void *window, int x, int y, int width, int height, int maximized) {
    WINDOWPLACEMENT placement = {0};
    placement.length = sizeof placement;
    placement.showCmd = IsWindowVisible(window) ? (maximized ? SW_SHOWMAXIMIZED : SW_SHOWNORMAL) : SW_HIDE;
    placement.rcNormalPosition.left = x;
    placement.rcNormalPosition.top = y;
    placement.rcNormalPosition.right = x + width;
    placement.rcNormalPosition.bottom = y + height;
    SetWindowPlacement(window, &placement);
}

// MARK: Window geometry

int spar_win_bounds(void *window, int *x, int *y, int *width, int *height) {
    RECT bounds;
    if (!IsWindow(window) || !GetWindowRect(window, &bounds)) {
        return 0;
    }
    *x = bounds.left;
    *y = bounds.top;
    *width = bounds.right - bounds.left;
    *height = bounds.bottom - bounds.top;
    return 1;
}

void spar_win_client_size(void *window, int *width, int *height) {
    RECT client = {0};
    GetClientRect(window, &client);
    *width = client.right - client.left;
    *height = client.bottom - client.top;
}

int spar_win_is_visible(void *window) { return IsWindowVisible(window) ? 1 : 0; }

double spar_win_scale_of(void *window) {
    UINT dpi = GetDpiForWindow(window);
    return (dpi ? dpi : 96) / 96.0;
}

// MARK: Notification area icons

// A window class for windows that are hidden or borderless: one name, one registration, the
// shared window procedure.
static ATOM register_utility_class(const WCHAR *name, ATOM *registered, int with_background) {
    if (!*registered) {
        WNDCLASSEXW description = {0};
        description.cbSize = sizeof description;
        description.lpfnWndProc = window_procedure;
        description.hInstance = GetModuleHandleW(NULL);
        description.hCursor = LoadCursorW(NULL, (LPCWSTR)IDC_ARROW);
        description.hbrBackground = with_background ? (HBRUSH)(COLOR_WINDOW + 1) : NULL;
        description.lpszClassName = name;
        *registered = RegisterClassExW(&description);
    }
    return *registered;
}

static void *new_utility_window(
    const WCHAR *class_name, DWORD style, DWORD extended_style, int width, int height,
    spar_win_procedure procedure, void *context) {
    become_dpi_aware();
    WindowContext *window_context = calloc(1, sizeof(WindowContext));
    if (!window_context) {
        return NULL;
    }
    window_context->procedure = procedure;
    window_context->context = context;
    HWND window = CreateWindowExW(
        extended_style, class_name, L"", style, 0, 0, width, height, NULL, NULL,
        GetModuleHandleW(NULL), window_context);
    if (!window) {
        set_error("Windows couldn't make a window (error %ld)", (long)GetLastError());
        free(window_context);
    }
    return window;
}

void *spar_tray_window_new(spar_win_procedure procedure, void *context) {
    static ATOM registered;
    if (!register_utility_class(L"SparTray", &registered, 0)) {
        set_error("Windows couldn't register a window class (error %ld)", (long)GetLastError());
        return NULL;
    }
    // WS_POPUP and no WS_VISIBLE: top-level, so it hears the shell's broadcasts, and never shown.
    return new_utility_window(L"SparTray", WS_POPUP, WS_EX_TOOLWINDOW, 0, 0, procedure, context);
}

uint32_t spar_tray_created_message(void) {
    static UINT message;
    if (!message) {
        message = RegisterWindowMessageW(L"TaskbarCreated");
    }
    return message;
}

int spar_tray_add(void *window, uint32_t id, const char *tip, void *icon) {
    NOTIFYICONDATAW data = {0};
    data.cbSize = sizeof data;
    data.hWnd = window;
    data.uID = id;
    data.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP | NIF_SHOWTIP;
    data.uCallbackMessage = SPAR_WM_TRAY;
    data.hIcon = icon;
    WCHAR *text = wide(tip);
    wcsncpy(data.szTip, text, (sizeof data.szTip / sizeof data.szTip[0]) - 1);
    free(text);
    if (!Shell_NotifyIconW(NIM_ADD, &data)) {
        set_error("the shell wouldn't add the menu bar icon (error %ld)", (long)GetLastError());
        return 0;
    }
    // Version 4 reports the icon's anchor and sends NIN_SELECT and NIN_KEYSELECT.
    data.uVersion = NOTIFYICON_VERSION_4;
    if (!Shell_NotifyIconW(NIM_SETVERSION, &data)) {
        set_error(
            "the shell wouldn't use version 4 for the menu bar icon (error %ld)",
            (long)GetLastError());
        Shell_NotifyIconW(NIM_DELETE, &data);
        return 0;
    }
    return 1;
}

void spar_tray_remove(void *window, uint32_t id) {
    NOTIFYICONDATAW data = {0};
    data.cbSize = sizeof data;
    data.hWnd = window;
    data.uID = id;
    Shell_NotifyIconW(NIM_DELETE, &data);
}

int spar_tray_rect(void *window, uint32_t id, int *left, int *top, int *right, int *bottom) {
    NOTIFYICONIDENTIFIER identifier = {0};
    identifier.cbSize = sizeof identifier;
    identifier.hWnd = window;
    identifier.uID = id;
    RECT rect = {0};
    HRESULT result = Shell_NotifyIconGetRect(&identifier, &rect);
    if (FAILED(result)) {
        set_error("the shell couldn't say where the menu bar icon is: 0x%08lx", (long)result);
        return 0;
    }
    *left = rect.left;
    *top = rect.top;
    *right = rect.right;
    *bottom = rect.bottom;
    return 1;
}

int spar_cursor_in_rect(int left, int top, int right, int bottom) {
    POINT cursor;
    if (!GetCursorPos(&cursor)) {
        return 0;
    }
    return cursor.x >= left && cursor.x < right && cursor.y >= top && cursor.y < bottom;
}

// MARK: Icons

int spar_icon_size(void) {
    become_dpi_aware();
    return GetSystemMetricsForDpi(SM_CXSMICON, GetDpiForSystem());
}

// The WIC class and interface ids, and the pixel format the image is decoded to, written out
// here so that nothing depends on which library defines them.
static const GUID spar_clsid_wic_factory = {
    0xcacaf262, 0x9370, 0x4615, {0xa1, 0x3b, 0x9f, 0x55, 0x39, 0xda, 0x4c, 0x0a}};
static const GUID spar_iid_wic_factory = {
    0xec5ec8a9, 0xc395, 0x4314, {0x9c, 0x77, 0x54, 0xd7, 0xa9, 0x35, 0xff, 0x70}};
static const GUID spar_pixel_format_pbgra = {
    0x6fddc324, 0x4e03, 0x4bfe, {0xb1, 0x85, 0x3d, 0x77, 0x76, 0x8d, 0xc9, 0x10}};

static void icon_failed(const char *what, HRESULT result) {
    char format[160];
    snprintf(format, sizeof format, "the menu bar image %s: 0x%%08lx", what);
    set_error(format, (long)result);
}

void *spar_icon_from_png(const void *bytes, size_t length, int size, int light) {
    if (!bytes || length == 0 || length > 0x7FFFFFFF || size <= 0 || size > 512) {
        set_error("the menu bar image is empty or its size isn't usable (%ld)", (long)size);
        return NULL;
    }
    // WIC is a COM API; this thread is in an apartment already when a page has loaded WebView2.
    HRESULT started = CoInitializeEx(NULL, COINIT_APARTMENTTHREADED);
    if (FAILED(started) && started != RPC_E_CHANGED_MODE) {
        icon_failed("couldn't start COM", started);
        return NULL;
    }

    IWICImagingFactory *factory = NULL;
    IWICStream *stream = NULL;
    IWICBitmapDecoder *decoder = NULL;
    IWICBitmapFrameDecode *frame = NULL;
    IWICFormatConverter *converter = NULL;
    IWICBitmapScaler *scaler = NULL;
    HBITMAP color = NULL;
    HBITMAP mask = NULL;
    unsigned char *mask_bits = NULL;
    void *icon = NULL;
    IWICBitmapSource *source = NULL;
    UINT width = 0;
    UINT height = 0;
    UINT fit_width = 0;
    UINT fit_height = 0;
    BITMAPINFO info = {0};
    void *pixels = NULL;
    HDC screen = NULL;
    UINT stride = 0;
    size_t mask_stride = 0;
    ICONINFO description = {0};
    HRESULT result;

    result = CoCreateInstance(
        &spar_clsid_wic_factory, NULL, CLSCTX_INPROC_SERVER, &spar_iid_wic_factory,
        (void **)&factory);
    if (FAILED(result)) {
        icon_failed("couldn't start the image decoder", result);
        goto done;
    }
    result = factory->lpVtbl->CreateStream(factory, &stream);
    if (FAILED(result)) {
        icon_failed("couldn't be read", result);
        goto done;
    }
    result = stream->lpVtbl->InitializeFromMemory(stream, (BYTE *)bytes, (DWORD)length);
    if (FAILED(result)) {
        icon_failed("couldn't be read", result);
        goto done;
    }
    result = factory->lpVtbl->CreateDecoderFromStream(
        factory, (IStream *)stream, NULL, WICDecodeMetadataCacheOnDemand, &decoder);
    if (FAILED(result)) {
        icon_failed("isn't an image Windows can read", result);
        goto done;
    }
    result = decoder->lpVtbl->GetFrame(decoder, 0, &frame);
    if (FAILED(result)) {
        icon_failed("has no picture", result);
        goto done;
    }
    result = factory->lpVtbl->CreateFormatConverter(factory, &converter);
    if (FAILED(result)) {
        icon_failed("couldn't be converted", result);
        goto done;
    }
    result = converter->lpVtbl->Initialize(
        converter, (IWICBitmapSource *)frame, &spar_pixel_format_pbgra, WICBitmapDitherTypeNone,
        NULL, 0.0, WICBitmapPaletteTypeCustom);
    if (FAILED(result)) {
        icon_failed("couldn't be converted", result);
        goto done;
    }

    source = (IWICBitmapSource *)converter;
    result = source->lpVtbl->GetSize(source, &width, &height);
    if (FAILED(result) || width == 0 || height == 0) {
        icon_failed("has no size", FAILED(result) ? result : E_FAIL);
        goto done;
    }
    // Fit the picture in the square: the longer side becomes `size`, the shorter keeps the
    // picture's proportions, and it's centered on a transparent canvas.
    {
        UINT longer = width > height ? width : height;
        fit_width = (UINT)(((unsigned long long)width * (UINT)size + longer / 2) / longer);
        fit_height = (UINT)(((unsigned long long)height * (UINT)size + longer / 2) / longer);
        if (fit_width == 0) {
            fit_width = 1;
        }
        if (fit_height == 0) {
            fit_height = 1;
        }
    }
    if (width != fit_width || height != fit_height) {
        result = factory->lpVtbl->CreateBitmapScaler(factory, &scaler);
        if (SUCCEEDED(result)) {
            result = scaler->lpVtbl->Initialize(
                scaler, source, fit_width, fit_height, WICBitmapInterpolationModeFant);
        }
        if (FAILED(result)) {
            icon_failed("couldn't be resized", result);
            goto done;
        }
        source = (IWICBitmapSource *)scaler;
    }

    // A top-down 32-bit bitmap with premultiplied alpha, which is what an icon with an alpha
    // channel is made from.
    info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    info.bmiHeader.biWidth = size;
    info.bmiHeader.biHeight = -size;
    info.bmiHeader.biPlanes = 1;
    info.bmiHeader.biBitCount = 32;
    info.bmiHeader.biCompression = BI_RGB;
    screen = GetDC(NULL);
    color = CreateDIBSection(screen, &info, DIB_RGB_COLORS, &pixels, NULL, 0);
    ReleaseDC(NULL, screen);
    if (!color || !pixels) {
        icon_failed("couldn't be drawn", E_OUTOFMEMORY);
        goto done;
    }
    stride = (UINT)size * 4;
    // The section starts out zero, which is transparent, so the bands around the picture stay so.
    {
        UINT left = ((UINT)size - fit_width) / 2;
        UINT top = ((UINT)size - fit_height) / 2;
        BYTE *origin = (BYTE *)pixels + (size_t)top * stride + (size_t)left * 4;
        result = source->lpVtbl->CopyPixels(
            source, NULL, stride, stride * (fit_height - 1) + fit_width * 4, origin);
    }
    if (FAILED(result)) {
        icon_failed("couldn't be drawn", result);
        goto done;
    }
    // A template image: each pixel keeps its alpha and takes one color, white for a dark
    // taskbar and black for a light one. The pixels are premultiplied, so white is alpha in
    // every channel and black is zero.
    {
        BYTE *bytes_out = (BYTE *)pixels;
        for (size_t offset = 0; offset < (size_t)stride * (size_t)size; offset += 4) {
            BYTE shade = light ? 0 : bytes_out[offset + 3];
            bytes_out[offset] = shade;
            bytes_out[offset + 1] = shade;
            bytes_out[offset + 2] = shade;
        }
    }
    // The mask is all zero: the color bitmap's alpha decides what shows.
    mask_stride = (((size_t)size + 15) / 16) * 2;
    mask_bits = calloc(mask_stride * (size_t)size, 1);
    if (!mask_bits) {
        icon_failed("couldn't be drawn", E_OUTOFMEMORY);
        goto done;
    }
    mask = CreateBitmap(size, size, 1, 1, mask_bits);
    if (!mask) {
        icon_failed("couldn't be drawn", E_OUTOFMEMORY);
        goto done;
    }
    description.fIcon = TRUE;
    description.hbmMask = mask;
    description.hbmColor = color;
    icon = CreateIconIndirect(&description);
    if (!icon) {
        icon_failed("couldn't be made into an icon", HRESULT_FROM_WIN32(GetLastError()));
        goto done;
    }

done:
    if (color) {
        DeleteObject(color);
    }
    if (mask) {
        DeleteObject(mask);
    }
    free(mask_bits);
    RELEASE(scaler);
    RELEASE(converter);
    RELEASE(frame);
    RELEASE(decoder);
    RELEASE(stream);
    RELEASE(factory);
    return icon;
}

int spar_taskbar_is_light(void) {
    DWORD light = 0;
    DWORD size = sizeof light;
    LSTATUS status = RegGetValueW(
        HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
        L"SystemUsesLightTheme", RRF_RT_REG_DWORD, NULL, &light, &size);
    // No value means a dark taskbar.
    return status == ERROR_SUCCESS && light != 0;
}

int spar_icon_read(void *icon, int size, unsigned char *bgra) {
    ICONINFO description = {0};
    if (!icon || size <= 0 || !bgra || !GetIconInfo(icon, &description)) {
        return 0;
    }
    BITMAPINFO info = {0};
    info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    info.bmiHeader.biWidth = size;
    info.bmiHeader.biHeight = -size;
    info.bmiHeader.biPlanes = 1;
    info.bmiHeader.biBitCount = 32;
    info.bmiHeader.biCompression = BI_RGB;
    HDC screen = GetDC(NULL);
    int rows = description.hbmColor
        ? GetDIBits(screen, description.hbmColor, 0, (UINT)size, bgra, &info, DIB_RGB_COLORS)
        : 0;
    ReleaseDC(NULL, screen);
    if (description.hbmColor) {
        DeleteObject(description.hbmColor);
    }
    if (description.hbmMask) {
        DeleteObject(description.hbmMask);
    }
    return rows == size;
}

int spar_tray_modify(void *window, uint32_t id, const char *tip, void *icon) {
    NOTIFYICONDATAW data = {0};
    data.cbSize = sizeof data;
    data.hWnd = window;
    data.uID = id;
    data.uFlags = NIF_ICON | NIF_TIP | NIF_SHOWTIP;
    data.hIcon = icon;
    WCHAR *text = wide(tip);
    wcsncpy(data.szTip, text, (sizeof data.szTip / sizeof data.szTip[0]) - 1);
    free(text);
    if (!Shell_NotifyIconW(NIM_MODIFY, &data)) {
        set_error("the shell wouldn't change the menu bar icon (error %ld)", (long)GetLastError());
        return 0;
    }
    return 1;
}

void *spar_icon_default(void) { return LoadIconW(NULL, MAKEINTRESOURCEW(32512)); }

void spar_icon_destroy(void *icon) {
    if (icon) {
        DestroyIcon(icon);
    }
}

// MARK: Popups

void *spar_popup_new(spar_win_procedure procedure, void *context) {
    static ATOM registered;
    if (!register_utility_class(L"SparPopup", &registered, 1)) {
        set_error("Windows couldn't register a window class (error %ld)", (long)GetLastError());
        return NULL;
    }
    HWND window = new_utility_window(
        L"SparPopup", WS_POPUP | WS_BORDER, WS_EX_TOOLWINDOW | WS_EX_TOPMOST, 320, 200, procedure,
        context);
    if (window) {
        // DWMWA_WINDOW_CORNER_PREFERENCE is 33 and DWMWCP_ROUND is 2; Windows 11 rounds the
        // corners, and earlier versions ignore it.
        DWORD rounded = 2;
        DwmSetWindowAttribute(window, 33, &rounded, sizeof rounded);
    }
    return window;
}

static int clamp_int(int value, int low, int high) {
    if (high < low) {
        return low;
    }
    return value < low ? low : (value > high ? high : value);
}

void spar_popup_place(
    void *raw, int left, int top, int right, int bottom, double width, double height, int show) {
    HWND window = raw;
    RECT icon = {left, top, right, bottom};
    HMONITOR monitor = MonitorFromRect(&icon, MONITOR_DEFAULTTONEAREST);
    MONITORINFO monitor_info = {0};
    monitor_info.cbSize = sizeof monitor_info;
    if (!monitor || !GetMonitorInfoW(monitor, &monitor_info)) {
        return;
    }
    UINT dpi_x = 96;
    UINT dpi_y = 96;
    if (FAILED(GetDpiForMonitor(monitor, MDT_EFFECTIVE_DPI, &dpi_x, &dpi_y)) || dpi_x == 0) {
        dpi_x = 96;
    }
    double scale = dpi_x / 96.0;
    RECT size = {0, 0, (LONG)ceil(width * scale), (LONG)ceil(height * scale)};
    AdjustWindowRectExForDpi(
        &size, (DWORD)GetWindowLongW(window, GWL_STYLE), FALSE,
        (DWORD)GetWindowLongW(window, GWL_EXSTYLE), dpi_x);
    RECT work = monitor_info.rcWork;
    int outer_width = (int)fmin(size.right - size.left, work.right - work.left);
    int outer_height = (int)fmin(size.bottom - size.top, work.bottom - work.top);
    int x = clamp_int((left + right) / 2 - outer_width / 2, work.left, work.right - outer_width);
    int y = (top + bottom) / 2 >= (work.top + work.bottom) / 2 ? top - outer_height : bottom;
    y = clamp_int(y, work.top, work.bottom - outer_height);
    SetWindowPos(
        window, HWND_TOPMOST, x, y, outer_width, outer_height,
        SWP_NOACTIVATE | (show ? SWP_SHOWWINDOW : 0));
}

void spar_popup_hide(void *window) { ShowWindow(window, SW_HIDE); }

int spar_popup_owns(void *raw_popup, void *raw_window, uint32_t process) {
    HWND popup = raw_popup;
    HWND window = raw_window;
    if (!window) {
        return 0;
    }
    // Walk the owner chain: a list, a menu or a dialog the popup opened is owned by it.
    for (HWND each = window; each; each = GetWindow(each, GW_OWNER)) {
        if (each == popup) {
            return 1;
        }
    }
    if (process != 0) {
        DWORD owner = 0;
        GetWindowThreadProcessId(window, &owner);
        if (owner == process) {
            return 1;
        }
    }
    return 0;
}

void *spar_foreground_window(void) { return GetForegroundWindow(); }

uint32_t spar_process_id(void) { return GetCurrentProcessId(); }

void *spar_test_owned_window(void *owner) {
    return CreateWindowExW(
        WS_EX_TOOLWINDOW, L"STATIC", L"", WS_POPUP, 0, 0, 10, 10, owner, NULL,
        GetModuleHandleW(NULL), NULL);
}

// MARK: The About box

void spar_win_about(void *window, const char *name) {
    size_t length = strlen(name) + 7;
    char *title = malloc(length);
    snprintf(title, length, "About %s", name);
    WCHAR *caption = wide(title);
    WCHAR *text = wide(name);
    MessageBoxW(window, text, caption, MB_OK | MB_ICONINFORMATION);
    free(caption);
    free(text);
    free(title);
}

// MARK: File dialogs

#include <shobjidl.h>
#include <uiautomation.h>

static char *item_path(IShellItem *item) {
    LPWSTR path = NULL;
    if (FAILED(item->lpVtbl->GetDisplayName(item, SIGDN_FILESYSPATH, &path))) {
        return NULL;
    }
    char *result = narrow(path);
    CoTaskMemFree(path);
    return result;
}

int spar_file_dialog(
    void *owner, int save, int multiple, const char *const *suffixes, int count,
    const char *filter_name, const char *initial_name, char ***paths) {
    *paths = NULL;
    IFileDialog *dialog = NULL;
    HRESULT result = CoCreateInstance(
        save ? &CLSID_FileSaveDialog : &CLSID_FileOpenDialog, NULL, CLSCTX_INPROC_SERVER,
        save ? &IID_IFileSaveDialog : &IID_IFileOpenDialog, (void **)&dialog);
    if (FAILED(result)) {
        set_error("the file dialog couldn't start: 0x%08lx", (long)result);
        return -1;
    }
    FILEOPENDIALOGOPTIONS options = 0;
    dialog->lpVtbl->GetOptions(dialog, &options);
    options |= FOS_FORCEFILESYSTEM;
    if (save) {
        options |= FOS_OVERWRITEPROMPT;
    } else {
        options |= FOS_FILEMUSTEXIST | (multiple ? FOS_ALLOWMULTISELECT : 0);
    }
    dialog->lpVtbl->SetOptions(dialog, options);
    if (count > 0) {
        // "*.json;*.csv", under the filter's name.
        size_t length = 1;
        for (int i = 0; i < count; i++) {
            length += strlen(suffixes[i]) + 3;
        }
        char *spec = calloc(length, 1);
        size_t at = 0;
        for (int i = 0; i < count; i++) {
            at += snprintf(spec + at, length - at, i ? ";*.%s" : "*.%s", suffixes[i]);
        }
        WCHAR *wide_spec = wide(spec);
        WCHAR *wide_name = wide(filter_name);
        COMDLG_FILTERSPEC filter = {wide_name, wide_spec};
        dialog->lpVtbl->SetFileTypes(dialog, 1, &filter);
        dialog->lpVtbl->SetFileTypeIndex(dialog, 1);
        WCHAR *extension = wide(suffixes[0]);
        dialog->lpVtbl->SetDefaultExtension(dialog, extension);
        free(extension);
        free(wide_spec);
        free(wide_name);
        free(spec);
    }
    if (save && initial_name && *initial_name) {
        WCHAR *name = wide(initial_name);
        dialog->lpVtbl->SetFileName(dialog, name);
        free(name);
    }
    if (getenv("SPAR_TRACE")) {
        fprintf(stderr, "[Spar] trace: file dialog shows\n");
        fflush(stderr);
    }
    result = dialog->lpVtbl->Show(dialog, owner);
    if (getenv("SPAR_TRACE")) {
        fprintf(stderr, "[Spar] trace: file dialog returned 0x%08lx\n", (long)result);
        fflush(stderr);
    }
    int chosen = 0;
    if (result == HRESULT_FROM_WIN32(ERROR_CANCELLED)) {
        chosen = 0;
    } else if (FAILED(result)) {
        set_error("the file dialog failed: 0x%08lx", (long)result);
        chosen = -1;
    } else if (save) {
        IShellItem *item = NULL;
        if (SUCCEEDED(dialog->lpVtbl->GetResult(dialog, &item))) {
            char *path = item_path(item);
            if (path) {
                *paths = calloc(1, sizeof(char *));
                (*paths)[0] = path;
                chosen = 1;
            }
            RELEASE(item);
        }
    } else {
        IFileOpenDialog *open = (IFileOpenDialog *)dialog;
        IShellItemArray *items = NULL;
        DWORD total = 0;
        if (SUCCEEDED(open->lpVtbl->GetResults(open, &items)) &&
            SUCCEEDED(items->lpVtbl->GetCount(items, &total)) && total > 0) {
            *paths = calloc(total, sizeof(char *));
            for (DWORD i = 0; i < total; i++) {
                IShellItem *item = NULL;
                if (SUCCEEDED(items->lpVtbl->GetItemAt(items, i, &item))) {
                    char *path = item_path(item);
                    if (path) {
                        (*paths)[chosen++] = path;
                    }
                    RELEASE(item);
                }
            }
        }
        RELEASE(items);
    }
    RELEASE(dialog);
    return chosen;
}

void spar_free_strings(char **strings, int count) {
    for (int i = 0; i < count; i++) {
        free(strings[i]);
    }
    free(strings);
}

typedef struct DialogAnswer {
    char *path;
    DWORD process;
    HWND found;
} DialogAnswer;

static BOOL CALLBACK find_dialog(HWND window, LPARAM data) {
    DialogAnswer *answer = (DialogAnswer *)data;
    DWORD process = 0;
    GetWindowThreadProcessId(window, &process);
    WCHAR name[16] = {0};
    GetClassNameW(window, name, 16);
    if (process == answer->process && IsWindowVisible(window) && wcscmp(name, L"#32770") == 0) {
        answer->found = window;
        return FALSE;
    }
    return TRUE;
}

static BOOL CALLBACK list_window(HWND window, LPARAM data) {
    DWORD process = 0;
    GetWindowThreadProcessId(window, &process);
    if (process == (DWORD)data) {
        WCHAR name[64] = {0};
        WCHAR title[128] = {0};
        GetClassNameW(window, name, 64);
        GetWindowTextW(window, title, 128);
        char *name8 = narrow(name);
        char *title8 = narrow(title);
        fprintf(stderr, "[test] window %p class %s title \"%s\" visible %d\n", (void *)window, name8,
                title8, IsWindowVisible(window));
        // A message box's text, which says why it's there.
        HWND text = GetDlgItem(window, 0xFFFF);
        if (text) {
            WCHAR message[512] = {0};
            GetWindowTextW(text, message, 512);
            char *message8 = narrow(message);
            fprintf(stderr, "[test]   it says: %s\n", message8);
            free(message8);
        }
        free(name8);
        free(title8);
    }
    return TRUE;
}

/// Logs a step of answering a dialog, for the test's output.
static void answer_log(const char *format, long value) {
    fprintf(stderr, "[test] ");
    fprintf(stderr, format, value);
    fprintf(stderr, "\n");
    fflush(stderr);
}

/// The dialog's button with this automation id: "1" for Open or Save, "2" for Cancel.
static IUIAutomationElement *dialog_button(
    IUIAutomation *automation, IUIAutomationElement *dialog, const WCHAR *identifier) {
    VARIANT value;
    VariantInit(&value);
    value.vt = VT_BSTR;
    value.bstrVal = SysAllocString(identifier);
    IUIAutomationCondition *condition = NULL;
    IUIAutomationElement *button = NULL;
    if (SUCCEEDED(automation->lpVtbl->CreatePropertyCondition(
            automation, UIA_AutomationIdPropertyId, value, &condition))) {
        dialog->lpVtbl->FindFirst(dialog, TreeScope_Descendants, condition, &button);
    }
    RELEASE(condition);
    VariantClear(&value);
    return button;
}

/// Answers the dialog through UI Automation, as assistive technology operates it: the focused
/// name box takes the path through its Value pattern, and the button is invoked.
static void answer_with_automation(HWND window, const char *path) {
    IUIAutomation *automation = NULL;
    HRESULT result = CoCreateInstance(
        &CLSID_CUIAutomation, NULL, CLSCTX_INPROC_SERVER, &IID_IUIAutomation, (void **)&automation);
    if (FAILED(result)) {
        answer_log("UI Automation couldn't start: 0x%08lx", (long)result);
        return;
    }
    IUIAutomationElement *dialog = NULL;
    if (FAILED(automation->lpVtbl->ElementFromHandle(automation, window, &dialog)) || !dialog) {
        answer_log("UI Automation can't see the dialog (%ld)", 0);
        RELEASE(automation);
        return;
    }
    if (path) {
        // The name box has the focus when the dialog opens, as a user finds it.
        IUIAutomationValuePattern *name = NULL;
        HWND box = NULL;
        for (int tries = 0; tries < 100 && !name; tries++) {
            IUIAutomationElement *focused = NULL;
            if (SUCCEEDED(automation->lpVtbl->GetFocusedElement(automation, &focused)) && focused) {
                focused->lpVtbl->GetCurrentPatternAs(
                    focused, UIA_ValuePatternId, &IID_IUIAutomationValuePattern, (void **)&name);
                UIA_HWND handle = NULL;
                if (name && SUCCEEDED(focused->lpVtbl->get_CurrentNativeWindowHandle(focused, &handle))) {
                    box = (HWND)handle;
                }
            }
            RELEASE(focused);
            if (!name) {
                Sleep(50);
            }
        }
        if (name && box) {
            // Typed, character by character: the save dialog keeps its own record of the name,
            // which follows typing, not a value set on the box.
            SendMessageW(box, EM_SETSEL, 0, -1);
            WCHAR *wide_path = wide(path);
            for (WCHAR *character = wide_path; *character; character++) {
                SendMessageW(box, WM_CHAR, *character, 1);
            }
            free(wide_path);
            answer_log("typed the path into the name box (%ld)", 0);
            BSTR typed = NULL;
            if (SUCCEEDED(name->lpVtbl->get_CurrentValue(name, &typed)) && typed) {
                char *typed8 = narrow(typed);
                fprintf(stderr, "[test] the name box holds \"%s\"\n", typed8);
                free(typed8);
                SysFreeString(typed);
            }
        } else {
            answer_log("the focus isn't a box that takes text (%ld)", 0);
        }
        RELEASE(name);
        // A moment, as a user takes, for the dialog's suggestions to settle after typing.
        Sleep(300);
    }
    IUIAutomationElement *button = dialog_button(automation, dialog, path ? L"1" : L"2");
    IUIAutomationInvokePattern *invoke = NULL;
    if (button) {
        button->lpVtbl->GetCurrentPatternAs(
            button, UIA_InvokePatternId, &IID_IUIAutomationInvokePattern, (void **)&invoke);
    }
    if (invoke) {
        result = invoke->lpVtbl->Invoke(invoke);
        answer_log(path ? "pressed Open or Save: 0x%08lx" : "pressed Cancel: 0x%08lx", (long)result);
    } else {
        answer_log("the dialog has no button to press (%ld)", 0);
    }
    RELEASE(invoke);
    RELEASE(button);
    RELEASE(dialog);
    RELEASE(automation);
}

static DWORD WINAPI answer_file_dialog(LPVOID data) {
    DialogAnswer *answer = data;
    CoInitializeEx(NULL, COINIT_MULTITHREADED);
    for (int tries = 0; tries < 400 && !answer->found; tries++) {
        Sleep(50);
        EnumWindows(find_dialog, (LPARAM)answer);
    }
    if (answer->found) {
        answer_log("found the file dialog (%ld)", 1);
        answer_with_automation(answer->found, answer->path);
        // What's showing once the dialog has had time to act on the answer.
        Sleep(2000);
        answer_log("two seconds later, the process's windows:%.0ld", 0);
        EnumWindows(list_window, (LPARAM)answer->process);
    } else {
        answer_log("no file dialog appeared; the process's windows:%.0ld", 0);
        EnumWindows(list_window, (LPARAM)answer->process);
    }
    CoUninitialize();
    free(answer->path);
    free(answer);
    return 0;
}

void spar_test_answer_file_dialog(const char *path) {
    DialogAnswer *answer = calloc(1, sizeof(DialogAnswer));
    answer->path = path ? _strdup(path) : NULL;
    answer->process = GetCurrentProcessId();
    HANDLE thread = CreateThread(NULL, 0, answer_file_dialog, answer, 0, NULL);
    if (thread) {
        CloseHandle(thread);
    }
}

// MARK: The message loop

int spar_win_wait(void *handle, uint32_t milliseconds) {
    HANDLE handles[1] = {handle};
    DWORD count = handle ? 1 : 0;
    DWORD result = MsgWaitForMultipleObjectsEx(count, handles, milliseconds, QS_ALLINPUT, MWMO_INPUTAVAILABLE);
    if (count && result == WAIT_OBJECT_0) {
        return 0;
    }
    if (result == WAIT_OBJECT_0 + count) {
        return 1;
    }
    return 2;
}

int spar_win_pump(int *exit_code) {
    MSG message;
    while (PeekMessageW(&message, NULL, 0, 0, PM_REMOVE)) {
        if (message.message == WM_QUIT) {
            *exit_code = (int)message.wParam;
            return 1;
        }
        TranslateMessage(&message);
        DispatchMessageW(&message);
    }
    return 0;
}

// MARK: Single instance

static HANDLE instance_mutex;

static UINT instance_message(void) {
    static UINT message;
    if (!message) {
        message = RegisterWindowMessageW(L"SparActivateInstance");
    }
    return message;
}

typedef struct InstanceContext {
    spar_instance_callback callback;
    void *context;
} InstanceContext;

static LRESULT CALLBACK instance_procedure(
    HWND window, UINT message, WPARAM wparam, LPARAM lparam) {
    if (message == WM_NCCREATE) {
        CREATESTRUCTW *create = (CREATESTRUCTW *)lparam;
        SetWindowLongPtrW(window, GWLP_USERDATA, (LONG_PTR)create->lpCreateParams);
    }
    InstanceContext *instance = (InstanceContext *)GetWindowLongPtrW(window, GWLP_USERDATA);
    if (message == instance_message() && instance && instance->callback) {
        instance->callback(instance->context);
        return 0;
    }
    if (message == WM_NCDESTROY) {
        SetWindowLongPtrW(window, GWLP_USERDATA, 0);
        free(instance);
    }
    return DefWindowProcW(window, message, wparam, lparam);
}

int spar_instance_claim(const char *identifier) {
    WCHAR *id = wide(identifier);
    size_t length = wcslen(id) + 8;
    WCHAR *name = calloc(length, sizeof(WCHAR));
    // "Local\" keeps the name to the user's session, so two users can each run the app.
    wcscpy(name, L"Local\\");
    wcscat(name, id);
    free(id);
    HANDLE mutex = CreateMutexW(NULL, FALSE, name);
    DWORD error = GetLastError();
    free(name);
    if (!mutex) {
        // Without a mutex there's no telling; run rather than leave the user with no app.
        return 1;
    }
    if (error == ERROR_ALREADY_EXISTS) {
        CloseHandle(mutex);
        return 0;
    }
    instance_mutex = mutex;
    return 1;
}

int spar_instance_listen(const char *identifier, spar_instance_callback callback, void *context) {
    static ATOM registered;
    if (!registered) {
        WNDCLASSEXW description = {0};
        description.cbSize = sizeof description;
        description.lpfnWndProc = instance_procedure;
        description.hInstance = GetModuleHandleW(NULL);
        description.lpszClassName = L"SparInstance";
        registered = RegisterClassExW(&description);
    }
    InstanceContext *instance = calloc(1, sizeof(InstanceContext));
    instance->callback = callback;
    instance->context = context;
    WCHAR *id = wide(identifier);
    // A message-only window: it has no presence on screen and takes only posted messages.
    HWND window = CreateWindowExW(
        0, L"SparInstance", id, 0, 0, 0, 0, 0, HWND_MESSAGE, NULL, GetModuleHandleW(NULL),
        instance);
    free(id);
    if (!window) {
        set_error("Windows couldn't make the instance window (error %ld)", (long)GetLastError());
        free(instance);
        return 0;
    }
    return 1;
}

int spar_instance_activate(const char *identifier, uint32_t milliseconds) {
    WCHAR *id = wide(identifier);
    ULONGLONG deadline = GetTickCount64() + milliseconds;
    int found = 0;
    do {
        // The first instance owns the mutex a moment before its window exists.
        HWND window = FindWindowExW(HWND_MESSAGE, NULL, L"SparInstance", id);
        if (window) {
            DWORD process = 0;
            GetWindowThreadProcessId(window, &process);
            if (process) {
                // Windows lets a process take the foreground only when the foreground process
                // names it.
                AllowSetForegroundWindow(process);
            }
            found = PostMessageW(window, instance_message(), 0, 0) != 0;
            break;
        }
        Sleep(50);
    } while (GetTickCount64() < deadline);
    free(id);
    return found;
}

void spar_win_bring_forward(void *window) {
    if (IsIconic(window)) {
        ShowWindow(window, SW_RESTORE);
    }
    SetForegroundWindow(window);
}

void spar_win_quit(int code) { PostQuitMessage(code); }

int spar_win_apartment(void) {
    APTTYPE type;
    APTTYPEQUALIFIER qualifier;
    return SUCCEEDED(CoGetApartmentType(&type, &qualifier)) ? (int)type : -1;
}

#include <tlhelp32.h>

int spar_win_is_first_thread(void) {
    // The process's first thread is the oldest one in its snapshot.
    DWORD process = GetCurrentProcessId();
    HANDLE snapshot = CreateToolhelp32Snapshot(TH32CS_SNAPTHREAD, 0);
    if (snapshot == INVALID_HANDLE_VALUE) {
        return -1;
    }
    THREADENTRY32 entry = {0};
    entry.dwSize = sizeof entry;
    DWORD first = 0;
    ULONGLONG earliest = ~0ULL;
    for (BOOL more = Thread32First(snapshot, &entry); more; more = Thread32Next(snapshot, &entry)) {
        if (entry.th32OwnerProcessID != process) {
            continue;
        }
        HANDLE thread = OpenThread(THREAD_QUERY_LIMITED_INFORMATION, FALSE, entry.th32ThreadID);
        FILETIME created, exited, kernel, user;
        if (thread && GetThreadTimes(thread, &created, &exited, &kernel, &user)) {
            ULONGLONG when = ((ULONGLONG)created.dwHighDateTime << 32) | created.dwLowDateTime;
            if (when < earliest) {
                earliest = when;
                first = entry.th32ThreadID;
            }
        }
        if (thread) {
            CloseHandle(thread);
        }
    }
    CloseHandle(snapshot);
    return first == GetCurrentThreadId();
}

#endif
