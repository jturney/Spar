// A StatusNotifierItem over D-Bus, through GIO, which GTK already links: the tray icon of a
// MenuBarExtra on Linux. Included by shim.h, so it takes and returns plain pointers like the rest.
//
// The item owns org.kde.StatusNotifierItem-<pid>-<n> on the session bus (or, where it may not, as
// in a sandbox that can talk to the watcher but not own names, is known to the watcher by its
// connection's unique name), exports the
// org.kde.StatusNotifierItem interface at /StatusNotifierItem, watches for
// org.kde.StatusNotifierWatcher, and registers with it whenever it appears. Desktops with a
// watcher (KDE, and GNOME with an AppIndicator extension) show the item; stock GNOME has none.
//
// Everything runs on the thread that called spar_sni_start, which iterates the default main
// context. The callbacks are never called after spar_sni_close.

#ifndef SPAR_CGTK_STATUSNOTIFIER_H
#define SPAR_CGTK_STATUSNOTIFIER_H

#include <gio/gio.h>
#include <gdk/gdk.h>
#include <string.h>
#include <unistd.h>

/// Called when the user activates the item, with the pointer's position.
typedef void (*SparSniActivate)(gpointer data, int x, int y);

/// Called when the item becomes shown (registered with a watcher: 1) or isn't (no watcher, the
/// watcher went away, or it refused the item: 0).
typedef void (*SparSniState)(gpointer data, int registered);

typedef struct SparSni {
    gint refs;
    gboolean closed;
    gboolean name_owned;
    /// Whether the item couldn't own its name, and is registered by its connection's unique name.
    gboolean use_unique_name;
    gboolean watcher_present;
    /// What registering with the watcher came to: -1 not known yet, 0 refused, 1 accepted.
    int registration;
    /// Whether the watcher has a host that shows its items: -1 not known yet, 0 none, 1 one.
    int host;
    char *bus_name;
    char *id;
    char *title;
    char *icon_name;
    /// The icons as "(iiay)" variants, each ARGB32 in network byte order.
    GPtrArray *icons;
    GDBusConnection *connection;
    GDBusNodeInfo *node;
    guint owner_id;
    guint watch_id;
    guint object_id;
    guint host_signals[2];
    SparSniActivate activate;
    SparSniState state;
    gpointer data;
} SparSni;

static const char spar_sni_xml[] =
    "<node>"
    "  <interface name='org.kde.StatusNotifierItem'>"
    "    <property name='Category' type='s' access='read'/>"
    "    <property name='Id' type='s' access='read'/>"
    "    <property name='Title' type='s' access='read'/>"
    "    <property name='Status' type='s' access='read'/>"
    "    <property name='WindowId' type='u' access='read'/>"
    "    <property name='IconName' type='s' access='read'/>"
    "    <property name='IconPixmap' type='a(iiay)' access='read'/>"
    "    <property name='ItemIsMenu' type='b' access='read'/>"
    "    <method name='ContextMenu'>"
    "      <arg type='i' name='x' direction='in'/>"
    "      <arg type='i' name='y' direction='in'/>"
    "    </method>"
    "    <method name='Activate'>"
    "      <arg type='i' name='x' direction='in'/>"
    "      <arg type='i' name='y' direction='in'/>"
    "    </method>"
    "    <method name='SecondaryActivate'>"
    "      <arg type='i' name='x' direction='in'/>"
    "      <arg type='i' name='y' direction='in'/>"
    "    </method>"
    "    <method name='Scroll'>"
    "      <arg type='i' name='delta' direction='in'/>"
    "      <arg type='s' name='orientation' direction='in'/>"
    "    </method>"
    "  </interface>"
    "</node>";

static gint spar_sni_serial = 0;

static void spar_sni_unref(SparSni *item) {
    if (!g_atomic_int_dec_and_test(&item->refs)) {
        return;
    }
    g_free(item->bus_name);
    g_free(item->id);
    g_free(item->title);
    g_free(item->icon_name);
    g_ptr_array_free(item->icons, TRUE);
    if (item->node) {
        g_dbus_node_info_unref(item->node);
    }
    if (item->connection) {
        g_object_unref(item->connection);
    }
    g_free(item);
}

/// The destroy notify of everything that holds the item: the name, the watch, the exported object.
static void spar_sni_release(gpointer data) {
    spar_sni_unref(data);
}

static GVariant *spar_sni_get_property(
    GDBusConnection *connection, const gchar *sender, const gchar *object_path,
    const gchar *interface_name, const gchar *property_name, GError **error, gpointer data) {
    SparSni *item = data;
    if (strcmp(property_name, "Category") == 0) {
        return g_variant_new_string("ApplicationStatus");
    }
    if (strcmp(property_name, "Id") == 0) {
        return g_variant_new_string(item->id);
    }
    if (strcmp(property_name, "Title") == 0) {
        return g_variant_new_string(item->title);
    }
    if (strcmp(property_name, "Status") == 0) {
        return g_variant_new_string("Active");
    }
    if (strcmp(property_name, "WindowId") == 0) {
        return g_variant_new_uint32(0);
    }
    if (strcmp(property_name, "IconName") == 0) {
        return g_variant_new_string(item->icon_name ? item->icon_name : "");
    }
    if (strcmp(property_name, "ItemIsMenu") == 0) {
        return g_variant_new_boolean(FALSE);
    }
    if (strcmp(property_name, "IconPixmap") == 0) {
        return g_variant_new_array(
            G_VARIANT_TYPE("(iiay)"), (GVariant *const *)item->icons->pdata, item->icons->len);
    }
    g_set_error(
        error, G_DBUS_ERROR, G_DBUS_ERROR_UNKNOWN_PROPERTY, "no property %s", property_name);
    return NULL;
}

static void spar_sni_method_call(
    GDBusConnection *connection, const gchar *sender, const gchar *object_path,
    const gchar *interface_name, const gchar *method_name, GVariant *parameters,
    GDBusMethodInvocation *invocation, gpointer data) {
    SparSni *item = data;
    if (g_strcmp0(method_name, "Activate") == 0 || g_strcmp0(method_name, "SecondaryActivate") == 0
        || g_strcmp0(method_name, "ContextMenu") == 0) {
        // The item has no menu, so every kind of click shows its page.
        gint32 x = 0;
        gint32 y = 0;
        g_variant_get(parameters, "(ii)", &x, &y);
        g_dbus_method_invocation_return_value(invocation, NULL);
        if (!item->closed && item->activate) {
            item->activate(item->data, x, y);
        }
    } else if (g_strcmp0(method_name, "Scroll") == 0) {
        g_dbus_method_invocation_return_value(invocation, NULL);
    } else {
        g_dbus_method_invocation_return_error(
            invocation, G_DBUS_ERROR, G_DBUS_ERROR_UNKNOWN_METHOD, "no method %s", method_name);
    }
}

/// Says whether the item is shown, as soon as that is known: it is when the watcher took it and
/// has a host to show it, and it isn't when either is known to fail. A watcher with no host
/// shows nothing, so the item isn't shown, whatever the watcher accepted.
static void spar_sni_report(SparSni *item) {
    if (item->closed || !item->state || !item->watcher_present) {
        return;
    }
    if (item->registration == 0 || item->host == 0) {
        item->state(item->data, 0);
    } else if (item->registration == 1 && item->host == 1) {
        item->state(item->data, 1);
    }
}

static void spar_sni_registered(GObject *source, GAsyncResult *result, gpointer data) {
    SparSni *item = data;
    GError *error = NULL;
    GVariant *reply = g_dbus_connection_call_finish(G_DBUS_CONNECTION(source), result, &error);
    if (reply) {
        g_variant_unref(reply);
    }
    if (error) {
        g_error_free(error);
    }
    if (item->watcher_present) {
        item->registration = reply != NULL ? 1 : 0;
    }
    spar_sni_report(item);
    spar_sni_unref(item);
}

static void spar_sni_host_read(GObject *source, GAsyncResult *result, gpointer data) {
    SparSni *item = data;
    GError *error = NULL;
    GVariant *reply = g_dbus_connection_call_finish(G_DBUS_CONNECTION(source), result, &error);
    if (error) {
        g_error_free(error);
    }
    if (!item->closed && item->watcher_present) {
        // A watcher that doesn't answer is taken to have a host, as before the property was read.
        item->host = 1;
        if (reply) {
            GVariant *value = NULL;
            g_variant_get(reply, "(v)", &value);
            if (value && g_variant_is_of_type(value, G_VARIANT_TYPE_BOOLEAN)) {
                item->host = g_variant_get_boolean(value) ? 1 : 0;
            }
            if (value) {
                g_variant_unref(value);
            }
        }
        spar_sni_report(item);
    }
    if (reply) {
        g_variant_unref(reply);
    }
    spar_sni_unref(item);
}

/// Reads whether the watcher has a host.
static void spar_sni_read_host(SparSni *item) {
    g_atomic_int_inc(&item->refs);
    g_dbus_connection_call(
        item->connection, "org.kde.StatusNotifierWatcher", "/StatusNotifierWatcher",
        "org.freedesktop.DBus.Properties", "Get",
        g_variant_new("(ss)", "org.kde.StatusNotifierWatcher", "IsStatusNotifierHostRegistered"),
        G_VARIANT_TYPE("(v)"), G_DBUS_CALL_FLAGS_NONE, 5000, NULL, spar_sni_host_read, item);
}

static void spar_sni_host_signal(
    GDBusConnection *connection, const gchar *sender, const gchar *object_path,
    const gchar *interface_name, const gchar *signal_name, GVariant *parameters, gpointer data) {
    SparSni *item = data;
    if (!item->closed && item->watcher_present) {
        spar_sni_read_host(item);
    }
}

/// Asks the watcher to show the item, once the item is reachable and a watcher exists.
static void spar_sni_register(SparSni *item) {
    if (item->closed || !(item->name_owned || item->use_unique_name) || !item->watcher_present) {
        return;
    }
    // A watcher takes a name starting with ':' as the sender's unique name, with the item at
    // /StatusNotifierItem.
    const gchar *service = item->use_unique_name
        ? g_dbus_connection_get_unique_name(item->connection)
        : item->bus_name;
    g_atomic_int_inc(&item->refs);
    g_dbus_connection_call(
        item->connection, "org.kde.StatusNotifierWatcher", "/StatusNotifierWatcher",
        "org.kde.StatusNotifierWatcher", "RegisterStatusNotifierItem",
        g_variant_new("(s)", service), NULL, G_DBUS_CALL_FLAGS_NONE, 5000, NULL,
        spar_sni_registered, item);
}

static void spar_sni_watcher_appeared(
    GDBusConnection *connection, const gchar *name, const gchar *name_owner, gpointer data) {
    SparSni *item = data;
    item->watcher_present = TRUE;
    item->registration = -1;
    item->host = -1;
    if (!item->host_signals[0]) {
        static const char *const signals[] = {
            "StatusNotifierHostRegistered", "StatusNotifierHostUnregistered"};
        for (int i = 0; i < 2; i++) {
            item->host_signals[i] = g_dbus_connection_signal_subscribe(
                item->connection, "org.kde.StatusNotifierWatcher", "org.kde.StatusNotifierWatcher",
                signals[i], "/StatusNotifierWatcher", NULL, G_DBUS_SIGNAL_FLAGS_NONE,
                spar_sni_host_signal, item, NULL);
        }
    }
    spar_sni_read_host(item);
    spar_sni_register(item);
}

static void spar_sni_watcher_vanished(
    GDBusConnection *connection, const gchar *name, gpointer data) {
    SparSni *item = data;
    item->watcher_present = FALSE;
    item->registration = -1;
    item->host = -1;
    if (!item->closed && item->state) {
        item->state(item->data, 0);
    }
}

/// Starts watching for the watcher, which registers the item as soon as one is found.
static void spar_sni_watch(SparSni *item) {
    if (item->watch_id) {
        return;
    }
    g_atomic_int_inc(&item->refs);
    item->watch_id = g_bus_watch_name_on_connection(
        item->connection, "org.kde.StatusNotifierWatcher", G_BUS_NAME_WATCHER_FLAGS_NONE,
        spar_sni_watcher_appeared, spar_sni_watcher_vanished, item, spar_sni_release);
}

static void spar_sni_name_acquired(
    GDBusConnection *connection, const gchar *name, gpointer data) {
    SparSni *item = data;
    if (item->closed) {
        return;
    }
    item->name_owned = TRUE;
    // Watching starts only now, so a watcher found at once is told the name it can reach.
    spar_sni_watch(item);
}

static void spar_sni_name_lost(GDBusConnection *connection, const gchar *name, gpointer data) {
    SparSni *item = data;
    if (item->closed) {
        return;
    }
    item->name_owned = FALSE;
    if (!item->watch_id) {
        // The name was never ours, as in a sandbox that may talk to the watcher but not own
        // names, so the watcher is told the connection's unique name instead.
        item->use_unique_name = TRUE;
        spar_sni_watch(item);
        return;
    }
    if (item->state) {
        item->state(item->data, 0);
    }
}

/// Makes an item, not yet on the bus. `fallback_icon` is the icon theme name it shows when it has
/// no icon of its own.
static inline gpointer spar_sni_new(
    const char *id, const char *title, const char *fallback_icon, SparSniActivate activate,
    SparSniState state, gpointer data) {
    SparSni *item = g_new0(SparSni, 1);
    item->refs = 1;
    item->registration = -1;
    item->host = -1;
    item->bus_name = g_strdup_printf(
        "org.kde.StatusNotifierItem-%d-%d", (int)getpid(), g_atomic_int_add(&spar_sni_serial, 1) + 1);
    item->id = g_strdup(id);
    item->title = g_strdup(title);
    item->icon_name = g_strdup(fallback_icon);
    item->icons = g_ptr_array_new_with_free_func((GDestroyNotify)g_variant_unref);
    item->activate = activate;
    item->state = state;
    item->data = data;
    return item;
}

/// The name the item owns on the bus.
static inline const char *spar_sni_bus_name(gpointer item) {
    return ((SparSni *)item)->bus_name;
}

/// Adds the PNG at `path` to the item's icons, as the pixels the bus carries; FALSE when it
/// isn't an image. Call before spar_sni_start. With an icon, the item has no theme icon name.
static inline gboolean spar_sni_add_icon(gpointer pointer, const char *path) {
    SparSni *item = pointer;
    GError *error = NULL;
    GdkTexture *texture = gdk_texture_new_from_filename(path, &error);
    if (!texture) {
        if (error) {
            g_error_free(error);
        }
        return FALSE;
    }
    int width = gdk_texture_get_width(texture);
    int height = gdk_texture_get_height(texture);
    if (width <= 0 || height <= 0 || width > 512 || height > 512) {
        g_object_unref(texture);
        return FALSE;
    }
    gsize count = (gsize)width * (gsize)height;
    // GDK hands the pixels over as premultiplied 32-bit values with alpha in the top byte,
    // whatever the machine's byte order; the bus wants straight alpha, A R G B byte by byte.
    guint32 *pixels = g_new0(guint32, count);
    gdk_texture_download(texture, (guchar *)pixels, (gsize)width * 4);
    g_object_unref(texture);
    guchar *bytes = g_malloc(count * 4);
    for (gsize index = 0; index < count; index++) {
        guint32 pixel = pixels[index];
        guint alpha = pixel >> 24;
        guint red = (pixel >> 16) & 0xff;
        guint green = (pixel >> 8) & 0xff;
        guint blue = pixel & 0xff;
        if (alpha == 0) {
            red = green = blue = 0;
        } else if (alpha < 255) {
            red = MIN(255u, (red * 255u + alpha / 2) / alpha);
            green = MIN(255u, (green * 255u + alpha / 2) / alpha);
            blue = MIN(255u, (blue * 255u + alpha / 2) / alpha);
        }
        bytes[index * 4] = (guchar)alpha;
        bytes[index * 4 + 1] = (guchar)red;
        bytes[index * 4 + 2] = (guchar)green;
        bytes[index * 4 + 3] = (guchar)blue;
    }
    GVariant *array = g_variant_new_fixed_array(G_VARIANT_TYPE_BYTE, bytes, count * 4, 1);
    g_free(bytes);
    g_free(pixels);
    g_ptr_array_add(item->icons, g_variant_ref_sink(g_variant_new("(ii@ay)", width, height, array)));
    g_clear_pointer(&item->icon_name, g_free);
    return TRUE;
}

/// Puts the item on the session bus: it owns its name, exports its object, and registers with the
/// watcher now and whenever one appears; `state` says what comes of that. FALSE when there is no
/// session bus.
static inline gboolean spar_sni_start(gpointer pointer) {
    SparSni *item = pointer;
    GError *error = NULL;
    item->connection = g_bus_get_sync(G_BUS_TYPE_SESSION, NULL, &error);
    if (!item->connection) {
        if (error) {
            g_error_free(error);
        }
        return FALSE;
    }
    item->node = g_dbus_node_info_new_for_xml(spar_sni_xml, &error);
    GDBusInterfaceInfo *interface =
        item->node ? g_dbus_node_info_lookup_interface(item->node, "org.kde.StatusNotifierItem")
                   : NULL;
    if (!interface) {
        if (error) {
            g_error_free(error);
        }
        return FALSE;
    }
    GDBusInterfaceVTable vtable = {spar_sni_method_call, spar_sni_get_property, NULL, {0}};
    g_atomic_int_inc(&item->refs);
    item->object_id = g_dbus_connection_register_object(
        item->connection, "/StatusNotifierItem", interface, &vtable, item, spar_sni_release,
        &error);
    if (item->object_id == 0) {
        // The destroy notify isn't called when registering fails.
        spar_sni_unref(item);
        if (error) {
            g_error_free(error);
        }
        return FALSE;
    }
    g_atomic_int_inc(&item->refs);
    item->owner_id = g_bus_own_name_on_connection(
        item->connection, item->bus_name, G_BUS_NAME_OWNER_FLAGS_DO_NOT_QUEUE,
        spar_sni_name_acquired, spar_sni_name_lost, item, spar_sni_release);
    return TRUE;
}

/// Takes the item off the bus, which makes the watcher drop it, and gives up the caller's
/// reference. Nothing is called back afterwards.
static inline void spar_sni_close(gpointer pointer) {
    SparSni *item = pointer;
    item->closed = TRUE;
    for (int i = 0; i < 2; i++) {
        if (item->host_signals[i]) {
            g_dbus_connection_signal_unsubscribe(item->connection, item->host_signals[i]);
            item->host_signals[i] = 0;
        }
    }
    if (item->watch_id) {
        g_bus_unwatch_name(item->watch_id);
        item->watch_id = 0;
    }
    if (item->object_id) {
        g_dbus_connection_unregister_object(item->connection, item->object_id);
        item->object_id = 0;
    }
    if (item->owner_id) {
        g_bus_unown_name(item->owner_id);
        item->owner_id = 0;
    }
    spar_sni_unref(item);
}

/// The height of the monitor first in GDK's list, or 0 when there is none.
static inline int spar_primary_monitor_height(void) {
    GdkDisplay *display = gdk_display_get_default();
    if (!display) {
        return 0;
    }
    GListModel *monitors = gdk_display_get_monitors(display);
    if (!monitors || g_list_model_get_n_items(monitors) == 0) {
        return 0;
    }
    GdkMonitor *monitor = g_list_model_get_item(monitors, 0);
    if (!monitor) {
        return 0;
    }
    GdkRectangle geometry;
    gdk_monitor_get_geometry(monitor, &geometry);
    g_object_unref(monitor);
    return geometry.height;
}

// MARK: Test support: a watcher and a client on a private connection to the session bus

static const char spar_test_watcher_xml[] =
    "<node>"
    "  <interface name='org.kde.StatusNotifierWatcher'>"
    "    <method name='RegisterStatusNotifierItem'>"
    "      <arg type='s' name='service' direction='in'/>"
    "    </method>"
    "    <signal name='StatusNotifierHostRegistered'/>"
    "    <signal name='StatusNotifierHostUnregistered'/>"
    "    <property name='IsStatusNotifierHostRegistered' type='b' access='read'/>"
    "    <property name='ProtocolVersion' type='i' access='read'/>"
    "    <property name='RegisteredStatusNotifierItems' type='as' access='read'/>"
    "  </interface>"
    "</node>";

typedef struct SparTestBus {
    GDBusConnection *connection;
    GDBusNodeInfo *node;
    guint owner_id;
    guint object_id;
    gboolean has_name;
    /// What the watcher answers for IsStatusNotifierHostRegistered.
    gboolean host_registered;
    /// The id of a name the bus owns for a test, to keep the item from owning it.
    guint taken_id;
    /// The services the watcher was asked to show, as strings.
    GPtrArray *registered;
    /// The senders of those registrations, one for each.
    GPtrArray *senders;
    /// The text of the last call's result, or NULL while it runs.
    char *result;
} SparTestBus;

/// A connection of its own to the session bus, so a watcher on it is another peer than the
/// process's shared connection.
static inline gpointer spar_test_bus_new(void) {
    GError *error = NULL;
    char *address = g_dbus_address_get_for_bus_sync(G_BUS_TYPE_SESSION, NULL, &error);
    if (!address) {
        if (error) {
            g_error_free(error);
        }
        return NULL;
    }
    GDBusConnection *connection = g_dbus_connection_new_for_address_sync(
        address,
        (GDBusConnectionFlags)(G_DBUS_CONNECTION_FLAGS_AUTHENTICATION_CLIENT
                               | G_DBUS_CONNECTION_FLAGS_MESSAGE_BUS_CONNECTION),
        NULL, NULL, &error);
    g_free(address);
    if (!connection) {
        if (error) {
            g_error_free(error);
        }
        return NULL;
    }
    SparTestBus *bus = g_new0(SparTestBus, 1);
    bus->connection = connection;
    bus->host_registered = TRUE;
    bus->registered = g_ptr_array_new_with_free_func(g_free);
    bus->senders = g_ptr_array_new_with_free_func(g_free);
    return bus;
}

static void spar_test_watcher_method_call(
    GDBusConnection *connection, const gchar *sender, const gchar *object_path,
    const gchar *interface_name, const gchar *method_name, GVariant *parameters,
    GDBusMethodInvocation *invocation, gpointer data) {
    SparTestBus *bus = data;
    if (g_strcmp0(method_name, "RegisterStatusNotifierItem") == 0) {
        const gchar *service = NULL;
        g_variant_get(parameters, "(&s)", &service);
        g_ptr_array_add(bus->registered, g_strdup(service));
        g_ptr_array_add(bus->senders, g_strdup(sender));
        g_dbus_method_invocation_return_value(invocation, NULL);
    } else {
        g_dbus_method_invocation_return_error(
            invocation, G_DBUS_ERROR, G_DBUS_ERROR_UNKNOWN_METHOD, "no method %s", method_name);
    }
}

static GVariant *spar_test_watcher_get_property(
    GDBusConnection *connection, const gchar *sender, const gchar *object_path,
    const gchar *interface_name, const gchar *property_name, GError **error, gpointer data) {
    if (strcmp(property_name, "IsStatusNotifierHostRegistered") == 0) {
        return g_variant_new_boolean(((SparTestBus *)data)->host_registered);
    }
    if (strcmp(property_name, "ProtocolVersion") == 0) {
        return g_variant_new_int32(0);
    }
    if (strcmp(property_name, "RegisteredStatusNotifierItems") == 0) {
        return g_variant_new_strv(NULL, 0);
    }
    g_set_error(
        error, G_DBUS_ERROR, G_DBUS_ERROR_UNKNOWN_PROPERTY, "no property %s", property_name);
    return NULL;
}

static void spar_test_watcher_name_acquired(
    GDBusConnection *connection, const gchar *name, gpointer data) {
    ((SparTestBus *)data)->has_name = TRUE;
}

/// Owns org.kde.StatusNotifierWatcher on the bus, answering RegisterStatusNotifierItem and
/// recording what it was given. FALSE when it couldn't export its object.
static inline gboolean spar_test_watcher_start(gpointer pointer) {
    SparTestBus *bus = pointer;
    GError *error = NULL;
    bus->node = g_dbus_node_info_new_for_xml(spar_test_watcher_xml, &error);
    GDBusInterfaceInfo *interface =
        bus->node
            ? g_dbus_node_info_lookup_interface(bus->node, "org.kde.StatusNotifierWatcher")
            : NULL;
    if (!interface) {
        if (error) {
            g_error_free(error);
        }
        return FALSE;
    }
    GDBusInterfaceVTable vtable = {
        spar_test_watcher_method_call, spar_test_watcher_get_property, NULL, {0}};
    bus->object_id = g_dbus_connection_register_object(
        bus->connection, "/StatusNotifierWatcher", interface, &vtable, bus, NULL, &error);
    if (bus->object_id == 0) {
        if (error) {
            g_error_free(error);
        }
        return FALSE;
    }
    bus->owner_id = g_bus_own_name_on_connection(
        bus->connection, "org.kde.StatusNotifierWatcher", G_BUS_NAME_OWNER_FLAGS_DO_NOT_QUEUE,
        spar_test_watcher_name_acquired, NULL, bus, NULL);
    return TRUE;
}

/// Sets whether the watcher has a host, and says so with the signal the spec gives for it, when
/// the watcher is on the bus.
static inline void spar_test_watcher_set_host(gpointer pointer, int registered) {
    SparTestBus *bus = pointer;
    bus->host_registered = registered != 0;
    if (bus->object_id) {
        g_dbus_connection_emit_signal(
            bus->connection, NULL, "/StatusNotifierWatcher", "org.kde.StatusNotifierWatcher",
            registered ? "StatusNotifierHostRegistered" : "StatusNotifierHostUnregistered", NULL,
            NULL);
    }
}

/// Whether the watcher owns its name yet.
static inline gboolean spar_test_watcher_has_name(gpointer pointer) {
    return ((SparTestBus *)pointer)->has_name;
}

static inline int spar_test_watcher_count(gpointer pointer) {
    return (int)((SparTestBus *)pointer)->registered->len;
}

/// The service the watcher was given `index`th, to be freed with g_free.
static inline char *spar_test_watcher_service(gpointer pointer, int index) {
    SparTestBus *bus = pointer;
    if (index < 0 || (guint)index >= bus->registered->len) {
        return NULL;
    }
    return g_strdup(g_ptr_array_index(bus->registered, index));
}

/// The unique name of the connection that registered the `index`th service, to be freed with
/// g_free.
static inline char *spar_test_watcher_sender(gpointer pointer, int index) {
    SparTestBus *bus = pointer;
    if (index < 0 || (guint)index >= bus->senders->len) {
        return NULL;
    }
    return g_strdup(g_ptr_array_index(bus->senders, index));
}

/// Owns `name` on the bus, so that nothing else can.
static inline void spar_test_name_take(gpointer pointer, const char *name) {
    SparTestBus *bus = pointer;
    bus->taken_id = g_bus_own_name_on_connection(
        bus->connection, name, G_BUS_NAME_OWNER_FLAGS_DO_NOT_QUEUE, NULL, NULL, NULL, NULL);
}

/// Gives the watcher's name up, which makes the bus tell its watchers it's gone.
static inline void spar_test_watcher_stop(gpointer pointer) {
    SparTestBus *bus = pointer;
    if (bus->owner_id) {
        g_bus_unown_name(bus->owner_id);
        bus->owner_id = 0;
    }
    if (bus->object_id) {
        g_dbus_connection_unregister_object(bus->connection, bus->object_id);
        bus->object_id = 0;
    }
    bus->has_name = FALSE;
}

/// Closes the connection, ending everything on it, and frees the bus.
static inline void spar_test_bus_free(gpointer pointer) {
    SparTestBus *bus = pointer;
    spar_test_watcher_stop(bus);
    g_dbus_connection_close_sync(bus->connection, NULL, NULL);
    g_object_unref(bus->connection);
    if (bus->node) {
        g_dbus_node_info_unref(bus->node);
    }
    g_ptr_array_free(bus->registered, TRUE);
    g_ptr_array_free(bus->senders, TRUE);
    g_free(bus->result);
    g_free(bus);
}

/// Whether anything owns `name` on the bus now. Answered by the bus, so it doesn't need the main
/// loop.
static inline gboolean spar_test_name_has_owner(gpointer pointer, const char *name) {
    SparTestBus *bus = pointer;
    GError *error = NULL;
    GVariant *reply = g_dbus_connection_call_sync(
        bus->connection, "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
        "NameHasOwner", g_variant_new("(s)", name), G_VARIANT_TYPE("(b)"), G_DBUS_CALL_FLAGS_NONE,
        5000, NULL, &error);
    if (!reply) {
        if (error) {
            g_error_free(error);
        }
        return FALSE;
    }
    gboolean owned = FALSE;
    g_variant_get(reply, "(b)", &owned);
    g_variant_unref(reply);
    return owned;
}

/// The text of a property: a string as it is, and the icons as `<width>x<height>:<hex>`, the hex
/// being the pixels' bytes, joined with ";".
static char *spar_test_describe(GVariant *value) {
    if (g_variant_is_of_type(value, G_VARIANT_TYPE("a(iiay)"))) {
        GString *text = g_string_new("");
        GVariantIter iter;
        g_variant_iter_init(&iter, value);
        GVariant *icon;
        while ((icon = g_variant_iter_next_value(&iter))) {
            gint32 width = 0;
            gint32 height = 0;
            GVariant *array = NULL;
            g_variant_get(icon, "(ii@ay)", &width, &height, &array);
            gsize length = 0;
            const guchar *bytes = g_variant_get_fixed_array(array, &length, 1);
            if (text->len > 0) {
                g_string_append_c(text, ';');
            }
            g_string_append_printf(text, "%dx%d:", width, height);
            for (gsize index = 0; index < length; index++) {
                g_string_append_printf(text, "%02x", bytes[index]);
            }
            g_variant_unref(array);
            g_variant_unref(icon);
        }
        return g_string_free(text, FALSE);
    }
    if (g_variant_is_of_type(value, G_VARIANT_TYPE_STRING)) {
        return g_strdup(g_variant_get_string(value, NULL));
    }
    return g_variant_print(value, FALSE);
}

static void spar_test_call_done(GObject *source, GAsyncResult *result, gpointer data) {
    SparTestBus *bus = data;
    GError *error = NULL;
    GVariant *reply = g_dbus_connection_call_finish(G_DBUS_CONNECTION(source), result, &error);
    g_clear_pointer(&bus->result, g_free);
    if (!reply) {
        bus->result = g_strdup_printf("error: %s", error ? error->message : "failed");
        if (error) {
            g_error_free(error);
        }
        return;
    }
    if (g_variant_is_of_type(reply, G_VARIANT_TYPE("(v)"))) {
        GVariant *value = NULL;
        g_variant_get(reply, "(v)", &value);
        bus->result = spar_test_describe(value);
        g_variant_unref(value);
    } else {
        bus->result = g_strdup("ok");
    }
    g_variant_unref(reply);
}

/// Starts reading a property of an item; the text arrives in spar_test_result.
static inline void spar_test_get_property(gpointer pointer, const char *service, const char *property) {
    SparTestBus *bus = pointer;
    g_clear_pointer(&bus->result, g_free);
    g_dbus_connection_call(
        bus->connection, service, "/StatusNotifierItem", "org.freedesktop.DBus.Properties", "Get",
        g_variant_new("(ss)", "org.kde.StatusNotifierItem", property), G_VARIANT_TYPE("(v)"),
        G_DBUS_CALL_FLAGS_NONE, 5000, NULL, spar_test_call_done, bus);
}

/// Starts calling Activate on an item, as a shell does on a click.
static inline void spar_test_activate(gpointer pointer, const char *service, int x, int y) {
    SparTestBus *bus = pointer;
    g_clear_pointer(&bus->result, g_free);
    g_dbus_connection_call(
        bus->connection, service, "/StatusNotifierItem", "org.kde.StatusNotifierItem", "Activate",
        g_variant_new("(ii)", x, y), NULL, G_DBUS_CALL_FLAGS_NONE, 5000, NULL,
        spar_test_call_done, bus);
}

/// The text a started call produced, to be freed with g_free, or NULL while it runs.
static inline char *spar_test_result(gpointer pointer) {
    SparTestBus *bus = pointer;
    return g_strdup(bus->result);
}

#endif
