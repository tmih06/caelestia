pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Notifications
import Caelestia
import Caelestia.Config
import Caelestia.I18n
import Caelestia.State
import qs.components.misc
import qs.services
import qs.utils

Singleton {
    id: root

    property list<NotifData> list: []
    // Derived views are updated by refreshDerived() instead of bindings, so
    // closing many notifications does not rescan the list once per close.
    property list<NotifData> notClosed: []
    property var openByApp: new Map()
    property var openSet: new Set()
    readonly property list<NotifData> popups: list.filter(n => n.popup)

    property bool loaded
    property var pendingRemovals: new Set()
    property bool removalScheduled

    function refreshDerived(): void {
        const open = [];
        const byApp = new Map();
        for (const notif of list) {
            if (notif.closed)
                continue;

            open.push(notif);
            const group = byApp.get(notif.appName);
            if (group)
                group.push(notif);
            else
                byApp.set(notif.appName, [notif]);
        }
        notClosed = open;
        openByApp = byApp;
        openSet = new Set(open);
    }

    function scheduleRemoval(notif: NotifData): void {
        if (notif.destroying || pendingRemovals.has(notif))
            return;

        pendingRemovals.add(notif);
        if (removalScheduled)
            return;

        removalScheduled = true;
        Qt.callLater(flushRemovals);
    }

    function flushRemovals(): void {
        removalScheduled = false;

        const pending = pendingRemovals;
        pendingRemovals = new Set();
        if (pending.size === 0)
            return;

        // A notification can pick up a lock between being scheduled and this
        // flush, in which case its delegate removes it when it is unlocked.
        for (const notif of pending) {
            if (notif.destroying || notif.locks.size > 0)
                pending.delete(notif);
        }

        if (pending.size === 0) {
            // Closed notifications may still be held by a delegate, but they
            // must already disappear from the open lists.
            refreshDerived();
            return;
        }

        // Publish the shortened list once instead of once per notification.
        const remaining = [];
        for (const notif of list) {
            if (!pending.has(notif))
                remaining.push(notif);
        }

        for (const notif of pending) {
            notif.destroying = true;
            // Closing from this shell must tell the application; a close that
            // came from the server has already destroyed the notification.
            if (!notif.serverClosed)
                notif.notification?.dismiss();
            notif.destroy();
        }
        list = remaining;
    }

    function hasFullscreen(): bool {
        for (const monitor of Hypr.monitors.values) {
            if (monitor?.activeWorkspace?.toplevels.values.some(t => t.lastIpcObject.fullscreen > 1))
                return true;
        }
        return false;
    }

    function shouldShowPopup(): bool {
        if (PersistentState.doNotDisturb || ShellState.anySidebarOpen())
            return false;
        if (GlobalConfig.notifs.fullscreen === NotifsFullscreen.Off && hasFullscreen())
            return false;
        return true;
    }

    onListChanged: {
        refreshDerived();
        if (loaded)
            saveTimer.restart();
    }

    Connections {
        function onDoNotDisturbChanged(): void {
            if (!GlobalConfig.utilities.toasts.dndChanged)
                return;

            if (PersistentState.doNotDisturb)
                Toaster.toast(Tr.tr("Do not disturb enabled"), Tr.tr("Popup notifications are now disabled"), "do_not_disturb_on");
            else
                Toaster.toast(Tr.tr("Do not disturb disabled"), Tr.tr("Popup notifications are now enabled"), "do_not_disturb_off");
        }

        target: PersistentState
    }

    Timer {
        id: saveTimer

        interval: 1000
        onTriggered: storage.setText(JSON.stringify(root.notClosed.map(n => ({
                    time: n.time,
                    id: n.id,
                    summary: n.summary,
                    body: n.body,
                    appIcon: n.appIcon,
                    appName: n.appName,
                    image: n.image,
                    expireTimeout: n.expireTimeout,
                    urgency: n.urgency,
                    resident: n.resident,
                    hasActionIcons: n.hasActionIcons,
                    actions: n.actions
                }))))
    }

    NotificationServer {
        id: server

        keepOnReload: false
        actionsSupported: true
        bodyHyperlinksSupported: true
        bodyImagesSupported: true
        bodyMarkupSupported: true
        imageSupported: true
        persistenceSupported: true

        onNotification: notif => {
            notif.tracked = true;

            const comp = notifComp.createObject(root, {
                popup: root.shouldShowPopup(),
                notification: notif
            });
            root.list = [comp, ...root.list];
        }
    }

    FileView {
        id: storage

        printErrors: false
        path: `${Paths.state}/notifs.json`
        onLoaded: {
            const data = JSON.parse(text());
            for (const notif of data) {
                const properties = Object.assign({}, notif);

                // Backwards compatibility for old notifications
                if (properties.notificationId === undefined && properties.id !== undefined)
                    properties.notificationId = properties.id;

                delete properties.id;
                root.list.push(notifComp.createObject(root, properties));
            }
            root.list.sort((a, b) => b.time - a.time);
            root.refreshDerived();
            root.loaded = true;
        }
        onLoadFailed: err => {
            if (err === FileViewError.FileNotFound) {
                root.loaded = true;
                Qt.callLater(() => setText("[]"));
            }
        }
    }

    // qmllint disable unresolved-type
    CustomShortcut {
        // qmllint enable unresolved-type
        name: "clearNotifs"
        description: "Clear all notifications"
        onPressed: {
            for (const notif of root.list.slice())
                notif.close();
        }
    }

    // qmllint disable unresolved-type
    CustomShortcut {
        // qmllint enable unresolved-type
        name: "toggleDnd"
        description: "Toggle do not disturb"
        onPressed: {
            PersistentState.doNotDisturb = !PersistentState.doNotDisturb;
        }
    }

    IpcHandler {
        function clear(): void {
            for (const notif of root.list.slice())
                notif.close();
        }

        function isDndEnabled(): bool {
            return PersistentState.doNotDisturb;
        }

        function toggleDnd(): void {
            PersistentState.doNotDisturb = !PersistentState.doNotDisturb;
        }

        function enableDnd(): void {
            PersistentState.doNotDisturb = true;
        }

        function disableDnd(): void {
            PersistentState.doNotDisturb = false;
        }

        target: "notifs"
    }

    Component {
        id: notifComp

        NotifData {}
    }
}
