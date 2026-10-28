pragma Singleton
pragma ComponentBehavior: Bound

import "CalendarIcs.js" as Ical
import QtQuick
import Qt.labs.folderlistmodel
import Quickshell
import Quickshell.Io
import qs.utils

Singleton {
    id: root

    readonly property int maxFileChars: 4 * 1024 * 1024
    readonly property string directory: Quickshell.env("CAELESTIA_CALENDAR_DIR") || `${Paths.data}/calendar`
    readonly property string configPath: `${Paths.config}/calendar.json`
    readonly property var model: loader.item
    readonly property int sourceCount: root.model?.count ?? 0
    readonly property bool hasSources: root.sourceCount > 0 || root.remoteUrls.length > 0

    property bool folderReady: false
    property var events: []
    property int revision: 0

    property var views: ({})
    property var parsedFiles: ({})
    property var cache: ({})

    property var remoteUrls: []
    property var remoteParsed: ({})
    property var remoteFetchers: ({})
    property string remoteError: ""
    property int refreshMinutes: 15

    function eventsFor(date: date): var {
        const key = Ical.dayKey(date);
        const cached = root.cache[key];
        if (cached !== undefined)
            return cached;

        const result = Ical.eventsForDate(root.events, date);
        root.cache[key] = result;
        return result;
    }

    function rebuild(): void {
        const all = [];
        for (const path in root.parsedFiles) {
            const parsed = root.parsedFiles[path];
            if (!parsed)
                continue;
            for (const event of parsed)
                all.push(event);
        }
        for (const url in root.remoteParsed) {
            const parsed = root.remoteParsed[url];
            if (!parsed)
                continue;
            for (const event of parsed)
                all.push(event);
        }

        all.sort((a, b) => a.start - b.start);
        root.events = all;
        root.cache = ({});
        root.revision++;
    }

    function setSourceText(path: string, text: string): void {
        if (!path)
            return;

        if (text.length > root.maxFileChars) {
            console.warn(lc, `Ignoring ${path}: file exceeds ${root.maxFileChars} characters`);
            delete root.parsedFiles[path];
            root.rebuild();
            return;
        }

        try {
            root.parsedFiles[path] = Ical.parse(text);
        } catch (error) {
            console.warn(lc, `Unable to parse ${path}: ${error}`);
            delete root.parsedFiles[path];
        }

        root.rebuild();
    }

    function dropSource(path: string): void {
        if (!path)
            return;

        const view = root.views[path];
        if (view) {
            delete root.views[path];
            Qt.callLater(() => view.destroy());
        }

        if (root.parsedFiles[path] !== undefined) {
            delete root.parsedFiles[path];
            root.rebuild();
        }
    }

    function syncSources(): void {
        if (!root.folderReady || !root.model)
            return;

        const seen = {};
        for (let i = 0; i < root.model.count; i++) {
            const path = String(root.model.get(i, "filePath") || "");
            if (!path)
                continue;

            seen[path] = true;
            if (root.views[path])
                continue;

            const view = sourceComponent.createObject(root, {
                sourcePath: path
            });
            if (view)
                root.views[path] = view;
        }

        for (const path in root.views) {
            if (seen[path])
                continue;
            root.dropSource(path);
        }
    }

    function folderUrl(path: string): url {
        return `file://${path.split("/").map(segment => encodeURIComponent(segment)).join("/")}`;
    }

    function loadConfig(text: string): void {
        try {
            const data = JSON.parse(text || "{}");
            const raw = Array.isArray(data.urls) ? data.urls : typeof data.url === "string" ? [data.url] : [];
            const urls = [];
            for (const entry of raw) {
                const url = String(entry || "").trim();
                if (/^https?:\/\//.test(url) && urls.indexOf(url) < 0)
                    urls.push(url);
            }

            const minutes = Number(data.refreshMinutes);
            const nextMinutes = Number.isFinite(minutes) && minutes >= 1 ? Math.floor(minutes) : 15;
            const sameUrls = urls.length === root.remoteUrls.length && urls.every((url, index) => url === root.remoteUrls[index]);
            const sameMinutes = nextMinutes === root.refreshMinutes;

            root.remoteUrls = urls;
            root.refreshMinutes = nextMinutes;
            if (!sameUrls || !sameMinutes)
                root.refreshRemote();
        } catch (error) {
            root.remoteError = `Config: ${error}`;
            console.warn(lc, `Unable to parse ${root.configPath}: ${error}`);
        }
    }

    function saveConfig(urls: var): string {
        const clean = [];
        for (const entry of urls) {
            const url = String(entry || "").trim();
            if (/^https?:\/\//.test(url) && clean.indexOf(url) < 0)
                clean.push(url);
        }

        configWriter.setText(`${JSON.stringify({
            urls: clean,
            refreshMinutes: root.refreshMinutes
        }, null, 2)}\n`);
        return clean.length > 0 ? `Saved ${clean.length} calendar URL(s)` : "Remote calendars cleared";
    }

    function refreshRemote(): void {
        for (const url in root.remoteFetchers) {
            const proc = root.remoteFetchers[url];
            if (proc) {
                proc.canceled = true;
                proc.running = false;
                Qt.callLater(() => proc.destroy());
            }
        }
        root.remoteFetchers = ({});

        for (const url in root.remoteParsed) {
            if (root.remoteUrls.indexOf(url) < 0)
                delete root.remoteParsed[url];
        }
        root.rebuild();

        for (const url of root.remoteUrls) {
            const proc = fetchComponent.createObject(root, {
                sourceUrl: url
            });
            if (proc) {
                root.remoteFetchers[url] = proc;
                proc.running = true;
            }
        }

        if (root.remoteUrls.length > 0) {
            remoteTimer.restart();
        } else {
            remoteTimer.stop();
            root.remoteError = "";
        }
    }

    function setRemoteText(url: string, text: string): void {
        if (!url)
            return;

        if (text.length > root.maxFileChars) {
            root.remoteError = "Remote calendar exceeds the size limit";
            console.warn(lc, root.remoteError);
            return;
        }

        try {
            root.remoteParsed[url] = Ical.parse(text);
            root.remoteError = "";
        } catch (error) {
            root.remoteError = `Unable to parse remote calendar: ${error}`;
            console.warn(lc, root.remoteError);
        }

        root.rebuild();
    }

    function finishRemote(url: string, code: int, errorText: string): void {
        if (code === 0)
            return;

        const detail = String(errorText || "").trim();
        root.remoteError = detail.length > 0 ? detail : `Calendar request failed (${code})`;
        console.warn(lc, `Unable to fetch remote calendar: ${root.remoteError}`);
    }

    Component.onCompleted: mkdir.running = true

    Process {
        id: mkdir

        command: ["mkdir", "-p", root.directory]
        onExited: code => {
            if (code === 0) {
                root.folderReady = true;
            } else {
                console.warn(lc, `Unable to create calendar directory ${root.directory}`);
            }
        }
    }

    Loader {
        id: loader

        active: root.folderReady
        sourceComponent: Component {
            FolderListModel {
                folder: root.folderUrl(root.directory)
                nameFilters: ["*.ics"]
                showDirs: false
                showHidden: false
                caseSensitive: false
                sortField: FolderListModel.Name
                onCountChanged: root.syncSources()
                onStatusChanged: {
                    if (status === FolderListModel.Ready)
                        root.syncSources();
                }
            }
        }
    }

    FileView {
        id: configReader

        path: root.configPath
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: root.loadConfig(text())
        onLoadFailed: error => {
            if (error === FileViewError.FileNotFound) {
                root.loadConfig("{}");
            } else {
                root.remoteError = `Config: ${error}`;
                console.warn(lc, `Unable to read ${root.configPath}: ${error}`);
            }
        }
    }

    FileView {
        id: configWriter

        path: root.configPath
        blockWrites: false
        atomicWrites: true
        printErrors: false
        onSaved: {
            Quickshell.execDetached(["chmod", "600", root.configPath]);
            configReader.reload();
        }
        onSaveFailed: error => {
            root.remoteError = `Config save failed: ${error}`;
            console.warn(lc, root.remoteError);
        }
    }

    Component {
        id: sourceComponent

        FileView {
            id: source

            property string sourcePath

            path: sourcePath
            watchChanges: true
            printErrors: false
            onFileChanged: reload()
            onLoaded: root.setSourceText(sourcePath, source.text())
            onLoadFailed: root.dropSource(sourcePath)
        }
    }

    Component {
        id: fetchComponent

        Process {
            id: fetch

            property string sourceUrl
            property bool canceled: false

            command: ["curl", "-fsSL", "--max-time", "30", "-A", "caelestia-shell", sourceUrl]
            stdout: StdioCollector {
                onStreamFinished: root.setRemoteText(fetch.sourceUrl, text)
            }
            stderr: StdioCollector {
                id: errors
            }
            onExited: code => {
                if (!fetch.canceled)
                    root.finishRemote(fetch.sourceUrl, code, errors.text);
            }
        }
    }

    Timer {
        id: remoteTimer

        running: root.remoteUrls.length > 0
        repeat: true
        interval: Math.max(1, root.refreshMinutes) * 60000
        onTriggered: root.refreshRemote()
    }

    IpcHandler {
        function setUrl(url: string): string {
            return root.saveConfig([url]);
        }

        function addUrl(url: string): string {
            return root.saveConfig(root.remoteUrls.concat([url]));
        }

        function clear(): string {
            return root.saveConfig([]);
        }

        function refresh(): string {
            root.refreshRemote();
            return "Refreshing calendars";
        }

        function status(): string {
            if (root.remoteUrls.length === 0)
                return "No remote calendar connected";
            return `${root.remoteUrls.length} remote calendar(s), ${root.events.length} event(s), refresh ${root.refreshMinutes} min${root.remoteError.length > 0 ? `, error: ${root.remoteError}` : ""}`;
        }

        target: "calendar"
    }

    LoggingCategory {
        id: lc

        name: "caelestia.qml.services.calendar"
        defaultLogLevel: LoggingCategory.Info
    }
}
