import QtQuick
import QtQuick.Layouts
import org.kde.plasma.plasmoid
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.components as PlasmaComponents
import org.kde.plasma.plasma5support as P5Support
import org.kde.kirigami as Kirigami

// Panel toggle for `immich game` (home/modules/local-llm). Click to switch;
// the tooltip shows what is running on the GPU. @gameMode@ is replaced by
// the Nix build with the absolute path, since plasmashell's PATH has no
// ~/.nix-profile/bin.
PlasmoidItem {
    id: root

    readonly property string cmd: "@gameMode@"
    property bool gameOn: false
    property bool switching: false
    property string ml: "?"
    property string models: ""
    property string vram: ""

    Plasmoid.icon: "input-gamepad-symbolic"
    // The icon IS the widget: shown inline in the panel, no popup. With a
    // compact-only applet and no full view, Plasma starts it expanded and
    // never builds the compact item.
    preferredRepresentation: fullRepresentation

    // Tooltip text. The inline full representation gets no applet tooltip
    // from Plasma, so the icon carries its own ToolTipArea with these.
    readonly property string tipMain: switching ? "Game Mode: switching…"
        : (gameOn ? "Game Mode: ON" : "Game Mode: OFF")
    readonly property string tipSub: {
        const lines = [];
        if (switching) {
            lines.push("Applying, wait a few seconds.");
        } else if (gameOn) {
            lines.push("GPU is free for games: Ollama unloaded, Immich ML stopped.");
            lines.push("Click to turn off and bring Immich ML back.");
        } else {
            lines.push("Immich ML and Ollama may use the GPU.");
            lines.push("Click to turn on before playing.");
        }
        lines.push("");
        lines.push("Immich ML: " + ml);
        lines.push("Ollama: " + (models.length ? models : "idle"));
        if (vram.length) lines.push(vram);
        return lines.join("\n");
    }
    toolTipMainText: tipMain
    toolTipSubText: tipSub

    P5Support.DataSource {
        id: exec
        engine: "executable"
        connectedSources: []
        onNewData: (source, data) => {
            disconnectSource(source);
            if (source.endsWith(" status")) {
                root.parseStatus(data["stdout"] || "");
            } else {
                root.switching = false;
                root.refresh();
            }
        }
    }

    function refresh() {
        exec.connectSource(cmd + " status");
    }

    function toggle() {
        if (switching) return;
        switching = true;
        exec.connectSource(cmd + (gameOn ? " off" : " on"));
    }

    function parseStatus(out) {
        for (const line of out.split("\n")) {
            const i = line.indexOf(":");
            if (i < 0) continue;
            const key = line.slice(0, i).trim();
            const val = line.slice(i + 1).trim();
            if (key === "game mode") gameOn = (val === "on");
            else if (key === "immich ML") ml = val;
            else if (key === "ollama") models = val;
            else if (key === "VRAM") vram = line.trim();
        }
    }

    Timer {
        interval: 15000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: if (!root.switching) root.refresh()
    }

    fullRepresentation: Kirigami.Icon {
        // Same size as the system tray icons next to it.
        Layout.minimumWidth: Kirigami.Units.iconSizes.smallMedium
        Layout.minimumHeight: Kirigami.Units.iconSizes.smallMedium
        Layout.preferredWidth: Kirigami.Units.iconSizes.smallMedium
        Layout.preferredHeight: Kirigami.Units.iconSizes.smallMedium
        Layout.maximumWidth: Kirigami.Units.iconSizes.medium
        Layout.maximumHeight: Kirigami.Units.iconSizes.medium
        // Breeze symbolic icon, monochrome like the rest of the panel; game
        // mode on tints it green.
        source: "input-gamepad-symbolic"
        fallback: "input-gaming"
        active: mouse.containsMouse
        color: root.gameOn ? Kirigami.Theme.positiveTextColor : Kirigami.Theme.textColor
        opacity: root.switching ? 0.4 : 1.0

        PlasmaCore.ToolTipArea {
            anchors.fill: parent
            mainText: root.tipMain
            subText: root.tipSub
            icon: "input-gamepad-symbolic"
            textFormat: Text.PlainText

            MouseArea {
                id: mouse
                anchors.fill: parent
                hoverEnabled: true
                // Fresh numbers when the pointer arrives, not up to 15 s old.
                onContainsMouseChanged: if (containsMouse && !root.switching) root.refresh()
                onClicked: root.toggle()
            }
        }

        PlasmaComponents.BusyIndicator {
            anchors.fill: parent
            visible: root.switching
            running: root.switching
        }
    }
}
