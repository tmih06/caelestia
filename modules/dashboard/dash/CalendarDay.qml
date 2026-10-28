pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Caelestia.Config
import Caelestia.I18n
import qs.components
import qs.components.containers
import qs.components.controls
import qs.services

Item {
    id: root

    required property date day
    property bool active: true

    readonly property int hourHeight: 32
    readonly property int minBlockHeight: 30
    readonly property int timeWidth: 46

    readonly property bool isToday: root.sameDay(root.day, root.now)
    readonly property var events: {
        CalendarEvents.revision; // Rebuild the query when sources change.
        return CalendarEvents.eventsFor(root.day);
    }
    readonly property var allDayEvents: root.events.filter(event => event.allDay)
    readonly property var timedEvents: root.events.filter(event => !event.allDay)

    property date now: new Date()

    signal closeRequested

    function sameDay(a: date, b: date): bool {
        return a.getFullYear() === b.getFullYear() && a.getMonth() === b.getMonth() && a.getDate() === b.getDate();
    }

    function formatTime(value: date): string {
        return Qt.formatDateTime(value, Units.twelveHourClock ? "h:mm AP" : "HH:mm");
    }

    function hourLabel(hour: int): string {
        return Qt.formatDateTime(new Date(2000, 0, 1, hour), Units.twelveHourClock ? "h AP" : "HH:mm");
    }

    function startMinutes(event: var): int {
        if (!root.sameDay(event.start, root.day))
            return 0;
        return Math.max(0, Math.min(1440, event.start.getHours() * 60 + event.start.getMinutes()));
    }

    function endMinutes(event: var): int {
        if (root.sameDay(event.end, root.day))
            return Math.max(0, Math.min(1440, event.end.getHours() * 60 + event.end.getMinutes()));

        if (event.end.getTime() >= root.endOfDay(root.day).getTime())
            return 1440;

        return 0;
    }

    function endOfDay(value: date): date {
        return new Date(value.getFullYear(), value.getMonth(), value.getDate() + 1);
    }

    function blockHeight(event: var): real {
        const duration = Math.max(0, root.endMinutes(event) - root.startMinutes(event));
        return Math.max(root.minBlockHeight, duration / 60 * root.hourHeight - 2);
    }

    function blockTime(event: var): string {
        if (event.end.getTime() <= event.start.getTime())
            return root.formatTime(event.start);
        return `${root.formatTime(event.start)} – ${root.formatTime(event.end)}`;
    }

    function eventAccent(event: var): color {
        const end = event.end.getTime();
        const start = event.start.getTime();
        const now = root.now.getTime();

        if (root.isToday && end <= now)
            return Colours.palette.m3outlineVariant;
        if (root.isToday && start <= now && now < end)
            return Colours.palette.m3primary;
        return event.allDay ? Colours.palette.m3tertiary : Colours.palette.m3secondary;
    }

    function eventTitleColour(event: var): color {
        if (root.isToday && event.start.getTime() <= root.now.getTime() && root.now.getTime() < event.end.getTime())
            return Colours.palette.m3primary;
        return Colours.palette.m3onSurface;
    }

    function eventOpacity(event: var): real {
        if (root.isToday && event.end.getTime() <= root.now.getTime())
            return 0.6;
        return 1;
    }

    function scrollToStart(): void {
        if (!timeline)
            return;

        let hour = 8;
        if (root.isToday) {
            hour = Math.max(0, root.now.getHours() - 1);
        } else if (root.timedEvents.length > 0) {
            hour = Math.max(0, root.timedEvents[0].start.getHours() - 1);
        }

        timeline.contentY = Math.max(0, Math.min(hour * root.hourHeight, timeline.contentHeight - timeline.height));
    }

    onDayChanged: Qt.callLater(root.scrollToStart)

    onActiveChanged: {
        if (root.active) {
            root.now = new Date();
            Qt.callLater(root.scrollToStart);
        }
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: Tokens.padding.medium
        spacing: Tokens.spacing.small

        RowLayout {
            Layout.fillWidth: true
            spacing: Tokens.spacing.small

            MaterialIcon {
                text: "event"
                color: Colours.palette.m3primary
                fontStyle: Tokens.font.icon.medium
            }

            StyledText {
                Layout.fillWidth: true
                text: Qt.formatDate(root.day, "ddd, d MMMM")
                color: Colours.palette.m3onSurface
                font: Tokens.font.title.small
                elide: Text.ElideRight
            }

            IconButton {
                isRound: true
                icon: "close"
                type: IconButton.Text
                font: Tokens.font.icon.builders.small.weight(Font.Bold).build()
                padding: Tokens.padding.small
                onClicked: root.closeRequested()
            }
        }

        StyledRect {
            Layout.fillWidth: true
            implicitHeight: 1
            color: Colours.palette.m3outlineVariant
        }

        StyledText {
            Layout.fillWidth: true
            visible: CalendarEvents.remoteError.length > 0
            text: Tr.tr("Calendar sync failed: %1").arg(CalendarEvents.remoteError)
            color: Colours.palette.m3error
            font: Tokens.font.label.small
            wrapMode: Text.WrapAtWordBoundaryOrAnywhere
        }

        ColumnLayout {
            Layout.fillWidth: true
            spacing: Tokens.spacing.extraSmall
            visible: root.allDayEvents.length > 0

            StyledText {
                text: Tr.tr("All day")
                color: Colours.palette.m3outline
                font: Tokens.font.label.small
            }

            Flow {
                Layout.fillWidth: true
                spacing: Tokens.spacing.extraSmall

                Repeater {
                    model: root.allDayEvents

                    StyledRect {
                        id: chip

                        required property var modelData

                        implicitWidth: chipText.implicitWidth + Tokens.padding.medium * 2
                        implicitHeight: chipText.implicitHeight + Tokens.padding.extraSmall * 2
                        radius: Tokens.rounding.full
                        color: Colours.layer(Colours.palette.m3primaryContainer, 1)

                        StyledText {
                            id: chipText

                            anchors.centerIn: parent
                            text: chip.modelData.summary.length > 0 ? chip.modelData.summary : Tr.tr("Untitled event")
                            color: Colours.palette.m3onPrimaryContainer
                            font: Tokens.font.label.small
                        }
                    }
                }
            }
        }

        StyledFlickable {
            id: timeline

            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true

            contentWidth: width
            contentHeight: root.hourHeight * 24
            flickableDirection: Flickable.VerticalFlick
            boundsBehavior: Flickable.StopAtBounds

            Component.onCompleted: Qt.callLater(root.scrollToStart)

            StyledScrollBar.vertical: StyledScrollBar {
                flickable: timeline
            }

            Item {
                width: timeline.width
                height: timeline.contentHeight

                Repeater {
                    model: 24

                    Item {
                        required property int index

                        y: index * root.hourHeight
                        width: timeline.width
                        height: root.hourHeight

                        StyledText {
                            width: root.timeWidth
                            text: root.hourLabel(index)
                            color: Colours.palette.m3outline
                            font: Tokens.font.label.small
                        }

                        StyledRect {
                            x: root.timeWidth + Tokens.spacing.small
                            width: parent.width - x
                            height: 1
                            color: Qt.alpha(Colours.palette.m3outlineVariant, 0.5)
                        }

                        StyledRect {
                            x: root.timeWidth + Tokens.spacing.small
                            y: parent.height / 2
                            width: parent.width - x
                            height: 1
                            color: Qt.alpha(Colours.palette.m3outlineVariant, 0.25)
                        }
                    }
                }

                Repeater {
                    model: root.timedEvents

                    StyledRect {
                        id: eventBlock

                        required property var modelData

                        readonly property int startMin: root.startMinutes(modelData)
                        readonly property int endMin: root.endMinutes(modelData)
                        readonly property bool past: root.isToday && modelData.end.getTime() <= root.now.getTime()

                        x: root.timeWidth + Tokens.spacing.small
                        y: root.startMin / 60 * root.hourHeight
                        width: timeline.width - x - Tokens.spacing.extraSmall
                        height: root.blockHeight(modelData)
                        radius: Tokens.rounding.small
                        color: Colours.layer(Colours.palette.m3surfaceContainerHighest, 1)
                        clip: true
                        opacity: root.eventOpacity(modelData)

                        StyledRect {
                            anchors.top: parent.top
                            anchors.bottom: parent.bottom
                            anchors.left: parent.left
                            width: 3
                            radius: Tokens.rounding.full
                            color: root.eventAccent(eventBlock.modelData)
                        }

                        ColumnLayout {
                            anchors.fill: parent
                            anchors.leftMargin: Tokens.padding.small + 3
                            anchors.margins: Tokens.padding.extraSmall
                            spacing: 0

                            StyledText {
                                Layout.fillWidth: true
                                text: eventBlock.modelData.summary.length > 0 ? eventBlock.modelData.summary : Tr.tr("Untitled event")
                                color: root.eventTitleColour(eventBlock.modelData)
                                font: Tokens.font.body.small
                                wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                                maximumLineCount: eventBlock.height > 44 ? 2 : 1
                                elide: Text.ElideRight
                            }

                            StyledText {
                                Layout.fillWidth: true
                                visible: eventBlock.height > 34
                                text: root.blockTime(eventBlock.modelData)
                                color: Colours.palette.m3outline
                                font: Tokens.font.mono.small
                                elide: Text.ElideRight
                            }

                            StyledText {
                                Layout.fillWidth: true
                                visible: eventBlock.height > 54 && eventBlock.modelData.location.length > 0
                                text: eventBlock.modelData.location
                                color: Colours.palette.m3outline
                                font: Tokens.font.label.small
                                elide: Text.ElideRight
                            }
                        }
                    }
                }

                StyledRect {
                    visible: root.isToday
                    x: root.timeWidth
                    y: (root.now.getHours() * 60 + root.now.getMinutes()) / 60 * root.hourHeight
                    width: timeline.width - x
                    height: 1
                    color: Colours.palette.m3primary
                    z: 2
                }
            }
        }
    }

    Timer {
        running: root.active && root.isToday
        interval: 30000
        repeat: true
        triggeredOnStart: true
        onTriggered: root.now = new Date()
    }
}
