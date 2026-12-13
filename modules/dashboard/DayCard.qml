pragma ComponentBehavior: Bound

import QtQuick
import Caelestia.Config
import qs.components
import qs.services
import qs.modules.dashboard.dash

Item {
    id: root

    required property Item anchorPanel
    required property date day
    property rect sourceRect: Qt.rect(0, 0, 0, 0)
    property bool expanded: false

    readonly property real windowWidth: root.anchorPanel.window ? root.anchorPanel.window.width : 1920
    readonly property real windowHeight: root.anchorPanel.window ? root.anchorPanel.window.height : 1080
    readonly property real openX: root.sourceRect.x + root.sourceRect.width + Tokens.spacing.small
    readonly property real openY: root.sourceRect.y
    readonly property real cardWidth: Math.max(300, Math.min(360, root.windowWidth - root.openX - Tokens.padding.large))
    readonly property real cardHeight: Math.max(340, Math.min(540, root.windowHeight - root.openY - Tokens.padding.large))
    readonly property rect openRect: Qt.rect(root.openX, root.openY, root.cardWidth, root.cardHeight)
    readonly property rect closedRect: Qt.rect(root.sourceRect.x, root.sourceRect.y, root.sourceRect.width, root.sourceRect.height)

    property bool shown: false
    property bool resetting: false
    property bool fadingOut: false
    property bool firstOpen: true

    readonly property int motionDuration: Tokens.anim.durations.small + 60
    readonly property int fadeDelay: Tokens.anim.durations.small + 40
    readonly property real fadeOffset: Tokens.padding.largeIncreased

    readonly property Item cardItem: card

    signal closeRequested

    function beginReset(): void {
        root.resetting = true;
        root.shown = true;
        Qt.callLater(() => {
            if (root.expanded)
                root.resetting = false;
        });
    }

    function syncShown(): void {
        fadeTimer.stop();

        if (root.expanded) {
            root.fadingOut = false;
            if (root.firstOpen) {
                root.firstOpen = false;
                root.beginReset();
            } else {
                root.shown = true;
                root.resetting = false;
            }
        } else {
            root.firstOpen = true;
            if (root.shown) {
                root.fadingOut = true;
                root.resetting = false;
                fadeTimer.restart();
            }
        }
    }

    onExpandedChanged: root.syncShown()

    Component.onCompleted: root.syncShown()

    visible: root.shown
    z: 1

    opacity: root.fadingOut ? 0 : 1

    transform: Translate {
        y: root.fadingOut ? -root.fadeOffset : 0

        Behavior on y {
            Anim {
                type: Anim.FastEffects
                duration: root.fadeDelay
            }
        }
    }

    Behavior on opacity {
        Anim {
            type: Anim.FastEffects
            duration: root.fadeDelay
        }
    }

    StyledRect {
        id: card

        x: (root.expanded || root.fadingOut) && !root.resetting ? root.openRect.x : root.closedRect.x
        y: (root.expanded || root.fadingOut) && !root.resetting ? root.openRect.y : root.closedRect.y
        width: (root.expanded || root.fadingOut) && !root.resetting ? root.openRect.width : root.closedRect.width
        height: (root.expanded || root.fadingOut) && !root.resetting ? root.openRect.height : root.closedRect.height
        radius: root.expanded && !root.resetting ? Tokens.rounding.extraLarge : Tokens.rounding.medium

        color: Colours.palette.m3surfaceContainerHigh

        Behavior on x {
            enabled: !root.resetting

            Anim {
                type: Anim.Standard
                duration: root.motionDuration
            }
        }

        Behavior on y {
            enabled: !root.resetting

            Anim {
                type: Anim.Standard
                duration: root.motionDuration
            }
        }

        Behavior on width {
            enabled: !root.resetting

            Anim {
                type: Anim.Standard
                duration: root.motionDuration
            }
        }

        Behavior on height {
            enabled: !root.resetting

            Anim {
                type: Anim.Standard
                duration: root.motionDuration
            }
        }

        Behavior on radius {
            enabled: !root.resetting

            Anim {
                type: Anim.Standard
                duration: root.motionDuration
            }
        }
    }

    Item {
        id: content

        x: card.x
        y: card.y
        width: card.width
        height: card.height
        clip: true
        opacity: root.expanded || root.fadingOut ? 1 : 0
        enabled: root.expanded

        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.AllButtons

            onWheel: event => event.accepted = true
        }

        Item {
            width: root.openRect.width
            height: root.openRect.height

            Loader {
                anchors.fill: parent
                active: root.shown

                sourceComponent: Component {
                    CalendarDay {
                        day: root.day
                        active: root.expanded
                        onCloseRequested: root.closeRequested()
                    }
                }
            }
        }
    }

    WheelHandler {
        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
        onWheel: event => event.accepted = true
    }

    Timer {
        id: fadeTimer

        interval: root.fadeDelay + 20
        onTriggered: {
            if (!root.expanded) {
                root.shown = false;
                root.fadingOut = false;
                root.resetting = true;
            }
        }
    }
}
