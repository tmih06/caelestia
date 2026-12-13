import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Caelestia.State

Scope {
    id: root

    // The inhibitor surface must stay mapped for the inhibitor to be honoured:
    // compositors check the surface state when the inhibitor is created, so an
    // inhibitor created for a surface that has not mapped yet (e.g. one created
    // lazily at the same moment inhibition is requested) can be ignored until
    // an unrelated surface state change. Keep the surface mapped from
    // startup and only enable inhibition once it has had time to map.
    property bool surfaceReady: false

    Connections {
        function onInhibitIdleChanged(): void {
            if (RuntimeState.inhibitIdle)
                RuntimeState.inhibitingIdleSince = new Date().getTime();
        }

        target: RuntimeState
    }

    IdleInhibitor {
        enabled: RuntimeState.inhibitIdle && root.surfaceReady
        window: PanelWindow {
            implicitWidth: 0
            implicitHeight: 0
            color: "transparent"
            mask: Region {}
        }
    }

    Timer {
        interval: 250
        running: true
        repeat: false
        onTriggered: root.surfaceReady = true
    }

    IpcHandler {
        function isEnabled(): bool {
            return RuntimeState.inhibitIdle;
        }

        function toggle(): void {
            RuntimeState.inhibitIdle = !RuntimeState.inhibitIdle;
        }

        function enable(): void {
            RuntimeState.inhibitIdle = true;
        }

        function disable(): void {
            RuntimeState.inhibitIdle = false;
        }

        target: "idleInhibitor"
    }
}
