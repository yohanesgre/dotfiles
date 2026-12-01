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

    Plasmoid.icon: "folder-pictures-symbolic"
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

    compactRepresentation: Kirigami.Icon {
        source: "folder-pictures-symbolic"
        fallback: "folder-pictures"
        active: mouse.containsMouse
        // Green while a review page is running, like game mode when on.
        color: root.reviewing ? Kirigami.Theme.positiveTextColor : Kirigami.Theme.textColor
        opacity: root.busy ? 0.4 : 1.0
        MouseArea {
            id: mouse
            anchors.fill: parent
            hoverEnabled: true
            onClicked: root.expanded = !root.expanded
        }
    }

    fullRepresentation: PlasmaExtras.Representation {
        Layout.minimumWidth: Kirigami.Units.gridUnit * 18
        Layout.minimumHeight: Kirigami.Units.gridUnit * 12

        header: PlasmaExtras.PlasmoidHeading {
            PlasmaExtras.Heading {
                level: 3
                text: "Immich Albums"
            }
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: Kirigami.Units.smallSpacing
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
                opacity: 0.8
                text: `${root.st.delete || 0} marked to delete · ${root.st.left_out || 0} left out`
            }
            PlasmaComponents.Label {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                opacity: 0.8
                text: (root.reviewing ? "Review page is running." : "Review page is not running.")
                    + (root.st.created ? `\nProposals from ${root.st.created.replace("T", " ").slice(0, 16)}.` : "")
            }

            GridLayout {
                Layout.fillWidth: true
                columns: 2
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
                wrapMode: Text.Wrap
                visible: root.message.length > 0
                opacity: 0.8
                font: Kirigami.Theme.smallFont
                text: root.message
            }
            Item { Layout.fillHeight: true }
        }
    }
}
