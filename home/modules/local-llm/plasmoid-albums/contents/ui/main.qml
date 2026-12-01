import QtQuick
import QtQuick.Layouts
import org.kde.plasma.plasmoid
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.components as PlasmaComponents
import org.kde.plasma.extras as PlasmaExtras
import org.kde.plasma.plasma5support as P5Support
import org.kde.kirigami as Kirigami

// Panel popup for `immich-albums` (home/modules/local-llm): counts from
// `immich-albums status`, and buttons for propose, the review page and apply.
// @panel@ is replaced by the Nix build with the helper's absolute path, since
// plasmashell's PATH has no ~/.nix-profile/bin. Apply opens in a terminal:
// its y/N questions are answered there, never from here.
PlasmoidItem {
    id: root

    readonly property string cmd: "@panel@"
    property var st: ({})
    property string busy: ""      // the action running, "" when idle
    property string message: ""
    readonly property bool reviewing: !!(st.review && st.review.url)

    Plasmoid.icon: "photo-symbolic"
    toolTipMainText: "Immich Albums"
    toolTipSubText: reviewing ? "Review page is running."
        : (st.proposals ? `${st.pending || 0} to review, ${st.approved || 0} approved` : "No proposals yet.")

    P5Support.DataSource {
        id: exec
        engine: "executable"
        connectedSources: []
        onNewData: (source, data) => {
            disconnectSource(source);
            const out = (data["stdout"] || "").trim();
            if (source.endsWith(" status")) {
                try { root.st = JSON.parse(out); } catch (e) { root.st = {}; }
                return;
            }
            const err = (data["stderr"] || "").trim();
            root.message = (out || err).split("\n").slice(-2).join("\n");
            root.busy = "";
            root.refresh();
        }
    }

    function refresh() { exec.connectSource(cmd + " status"); }

    function run(action) {
        if (busy) return;
        busy = action;
        message = "";
        exec.connectSource(cmd + " " + action);
    }

    Timer {
        interval: root.expanded ? 3000 : 30000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: if (!root.busy) root.refresh()
    }
    onExpandedChanged: if (expanded) refresh()

    compactRepresentation: MouseArea {
        id: compact
        // Same footprint as the system tray icons and the game-mode toggle
        // beside it; without these the icon stretches to the panel height.
        // A small gap on each side, about the system tray's own spacing, so it
        // does not crowd the game-mode toggle next to it.
        readonly property int iconSize: Kirigami.Units.iconSizes.smallMedium
        Layout.minimumWidth: iconSize + Kirigami.Units.smallSpacing * 2
        Layout.preferredWidth: iconSize + Kirigami.Units.smallSpacing * 2
        Layout.maximumWidth: iconSize + Kirigami.Units.smallSpacing * 2
        Layout.minimumHeight: iconSize
        Layout.preferredHeight: iconSize
        hoverEnabled: true
        onClicked: root.expanded = !root.expanded

        Kirigami.Icon {
            anchors.centerIn: parent
            width: compact.iconSize
            height: compact.iconSize
            // Thin-line picture glyph, the same weight as the tray icons;
            // folder-pictures-symbolic is solid-filled and reads as a block.
            source: "photo-symbolic"
            fallback: "folder-pictures-symbolic"
            active: compact.containsMouse
            // Green while a review page is running, like game mode when on.
            color: root.reviewing ? Kirigami.Theme.positiveTextColor : Kirigami.Theme.textColor
            opacity: root.busy ? 0.4 : 1.0
        }
        PlasmaComponents.BusyIndicator {
            anchors.centerIn: parent
            width: compact.iconSize
            height: compact.iconSize
            visible: !!root.busy
            running: !!root.busy
        }
    }

    fullRepresentation: ColumnLayout {
        id: popup
        // The popup is as tall as its content: min = preferred = max, so a
        // size Plasma remembered from an earlier version cannot pad it.
        readonly property int popupWidth: Kirigami.Units.gridUnit * 20
        Layout.minimumWidth: popupWidth
        Layout.preferredWidth: popupWidth
        Layout.maximumWidth: popupWidth
        Layout.minimumHeight: implicitHeight
        Layout.preferredHeight: implicitHeight
        Layout.maximumHeight: implicitHeight
        spacing: Kirigami.Units.largeSpacing

        PlasmaExtras.Heading {
            Layout.fillWidth: true
            Layout.topMargin: Kirigami.Units.smallSpacing
            Layout.leftMargin: Kirigami.Units.smallSpacing
            level: 3
            text: "Immich Albums"
        }

        ColumnLayout {
            Layout.fillWidth: true
            Layout.leftMargin: Kirigami.Units.smallSpacing
            Layout.rightMargin: Kirigami.Units.smallSpacing
            spacing: Kirigami.Units.smallSpacing

            PlasmaComponents.Label {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                text: root.st.proposals
                    ? `${root.st.pending || 0} to review · ${root.st.approved || 0} approved · ${root.st.skipped || 0} skipped`
                    : "No proposals yet. Start with Propose."
            }
            PlasmaComponents.Label {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                visible: !!(root.st.delete || root.st.left_out)
                opacity: 0.75
                text: `${root.st.delete || 0} marked to delete · ${root.st.left_out || 0} left out`
            }
            PlasmaComponents.Label {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                opacity: 0.75
                text: (root.reviewing ? "Review page is running." : "Review page is not running.")
                    + (root.st.created ? ` Proposals from ${root.st.created.replace("T", " ").slice(0, 16)}.` : "")
            }
        }

        GridLayout {
            Layout.fillWidth: true
            Layout.leftMargin: Kirigami.Units.smallSpacing
            Layout.rightMargin: Kirigami.Units.smallSpacing
            Layout.bottomMargin: root.message.length ? 0 : Kirigami.Units.smallSpacing
            columns: 2
            uniformCellWidths: true
            columnSpacing: Kirigami.Units.smallSpacing
            rowSpacing: Kirigami.Units.smallSpacing

            PlasmaComponents.Button {
                Layout.fillWidth: true
                icon.name: "view-refresh"
                text: root.busy === "propose" ? "Proposing…" : "Propose"
                enabled: !root.busy && !root.reviewing
                onClicked: root.run("propose")
                PlasmaComponents.ToolTip.text: root.reviewing
                    ? "Stop the review page first." : "Regroup photos in no album."
                PlasmaComponents.ToolTip.visible: hovered
            }
            PlasmaComponents.Button {
                Layout.fillWidth: true
                icon.name: "document-preview"
                text: root.busy === "review" ? "Starting…" : (root.reviewing ? "Open review" : "Review")
                enabled: !root.busy && !!root.st.proposals
                onClicked: root.run("review")
            }
            PlasmaComponents.Button {
                Layout.fillWidth: true
                icon.name: "process-stop"
                text: root.busy === "stop" ? "Stopping…" : "Stop review"
                enabled: !root.busy && root.reviewing
                onClicked: root.run("stop")
            }
            PlasmaComponents.Button {
                Layout.fillWidth: true
                icon.name: "dialog-ok-apply"
                text: "Apply…"
                enabled: !root.busy && !root.reviewing && !!(root.st.approved || root.st.delete)
                onClicked: root.run("apply")
                PlasmaComponents.ToolTip.text: root.reviewing
                    ? "Stop the review page first."
                    : "Opens a terminal; apply asks before changing anything."
                PlasmaComponents.ToolTip.visible: hovered
            }
        }

        PlasmaComponents.Label {
            Layout.fillWidth: true
            Layout.leftMargin: Kirigami.Units.smallSpacing
            Layout.rightMargin: Kirigami.Units.smallSpacing
            Layout.bottomMargin: Kirigami.Units.smallSpacing
            wrapMode: Text.Wrap
            visible: root.message.length > 0
            opacity: 0.75
            font: Kirigami.Theme.smallFont
            text: root.message
        }
    }
}
