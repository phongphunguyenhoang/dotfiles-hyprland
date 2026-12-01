// Sound: output and input volume (with mute), which device to use, the input level, and
// the volume of each app that is playing to the output (PipeWire through Quickshell).
// Monitor speakers (HDMI / DisplayPort outputs of the GPU) are named after the screen and
// its place (left / right), and outputs with no screen plugged in are hidden.
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pipewire

Page {
    id: p
    title: "Sound"

    readonly property var sink: Pipewire.defaultAudioSink
    readonly property var source: Pipewire.defaultAudioSource
    readonly property var nodes: Pipewire.nodes.values
    readonly property var sinks: nodes.filter(n => n.audio && n.isSink && !n.isStream)
    // The outputs listed: without GPU outputs that have no screen on them (kept apart from
    // sinks, which PwObjectTracker uses: filtering that one made a binding loop)
    readonly property var shownSinks: sinks.filter(n => p.present(n))
    readonly property var sources: nodes.filter(n => n.audio && !n.isSink && !n.isStream
                                                 && (n.name || "").indexOf(".monitor") < 0)
    readonly property var apps: links.linkGroups.map(g => g.source).filter(n => n && n.audio && n.isStream)

    function label(n) {
        if (!n) return ""
        const pr = n.properties || {}
        if (n.isStream) return pr["application.name"] || n.description || n.name
        const e = p.eldOf(n)
        if (e) return e.monitor + " · " + p.place(e.type)
        return n.description || n.nickname || n.name
    }

    // What each GPU audio output is connected to, from the screens themselves (ELD in
    // /proc/asound/cardC/eld#C.I: "C I type|name" per screen present), plus the screen
    // names left to right. PipeWire's own names for these outputs go stale after a replug.
    property var elds: ({})          // "card.index" -> { type, monitor }
    property var screens: []         // Hyprland output names, left to right
    property bool eldKnown: false
    function eldKey(n) {             // HDMI3 output of card 0 -> "0.2"
        const m = /HDMI(\d+)__sink/.exec(n ? n.name || "" : "")
        if (!m) return ""
        const pr = n.properties || {}
        return pr["api.alsa.pcm.card"] + "." + (m[1] - 1)
    }
    function eldOf(n) { const k = p.eldKey(n); return k ? p.elds[k] || null : null }
    // Hide a GPU output with no screen on it (keep everything when the ELD could not be read)
    function present(n) { return !p.eldKnown || p.eldKey(n) === "" || p.eldOf(n) !== null }
    // "HDMI-A-1 (left)": the screen on that kind of port, when there is only one such screen
    function place(type) {
        const prefix = type === "DisplayPort" ? "DP-" : "HDMI"
        const hits = p.screens.filter(s => s.startsWith(prefix))
        if (hits.length !== 1) return type
        const i = p.screens.indexOf(hits[0]), last = p.screens.length - 1
        const where = i === 0 ? "left" : i === last ? "right" : "middle"
        return hits[0] + " (" + where + ")"
    }
    Process {
        id: eldInfo
        running: true
        command: ["sh", "-c",
            "for f in /proc/asound/card*/eld#*; do " +
            "grep -qE '^monitor_present[[:space:]]+1' \"$f\" || continue; " +
            "c=${f#/proc/asound/card}; c=${c%%/*}; i=${f##*.}; " +
            "t=$(sed -n 's/^connection_type[[:space:]]*//p' \"$f\"); " +
            "n=$(sed -n 's/^monitor_name[[:space:]]*//p' \"$f\"); " +
            "printf 'E %s.%s %s|%s\\n' \"$c\" \"$i\" \"$t\" \"$n\"; done; " +
            "printf 'S %s\\n' \"$(hyprctl monitors -j | jq -c '[.[] | {name, x}] | sort_by(.x) | map(.name)')\""]
        stdout: StdioCollector {
            onStreamFinished: {
                const e = {}
                for (const line of text.split("\n")) {
                    if (line.startsWith("E ")) {
                        const sp = line.indexOf(" ", 2), bar = line.indexOf("|")
                        e[line.substring(2, sp)] = { type: line.substring(sp + 1, bar), monitor: line.substring(bar + 1) }
                    } else if (line.startsWith("S ")) {
                        try { p.screens = JSON.parse(line.substring(2)) } catch (err) {}
                    }
                }
                p.elds = e
                p.eldKnown = true
            }
        }
    }
    // Screens get plugged in and out while the page is open
    Timer { interval: 3000; running: Pal.open; repeat: true; onTriggered: { eldInfo.running = false; eldInfo.running = true } }
    onReopened: { eldInfo.running = false; eldInfo.running = true }
    function pct(n) { return n && n.audio ? Math.round(n.audio.volume * 100) + " %" : "" }

    // Audio properties are only live for tracked nodes
    PwObjectTracker { objects: [p.sink, p.source].concat(p.sinks, p.sources, p.apps) }
    PwNodeLinkTracker { id: links; node: p.sink }
    PwNodePeakMonitor { id: mic; node: p.source; enabled: p.source !== null }
    // A mute change (the Mute button here, or anything else) also sets the mic LED and the
    // headset jack's capture switch (bin/osd mic sync)
    Connections {
        target: p.source && p.source.audio ? p.source.audio : null
        function onMutedChanged() {
            Quickshell.execDetached(["sh", "-c", "exec \"$HOME/.local/bin/osd\" mic sync"])
        }
    }

    component VolumeRow: SRow {
        id: vr
        property var node: null
        property string glyph: ""
        icon: node && node.audio && node.audio.muted ? "" : glyph
        iconColor: node && node.audio && node.audio.muted ? Pal.urgent : Pal.muted
        Sld {
            anchors.verticalCenter: parent.verticalCenter
            width: 220 * Pal.ui
            value: vr.node && vr.node.audio ? vr.node.audio.volume : 0
            dim: vr.node && vr.node.audio ? vr.node.audio.muted : false
            onMoved: v => { if (vr.node && vr.node.audio) { vr.node.audio.volume = v; vr.node.audio.muted = false } }
        }
        Text {
            anchors.verticalCenter: parent.verticalCenter
            width: 40 * Pal.ui
            horizontalAlignment: Text.AlignRight
            text: p.pct(vr.node)
            color: Pal.muted; font.family: Pal.font; font.pixelSize: Pal.fsSmall
        }
        Btn {
            text: vr.node && vr.node.audio && vr.node.audio.muted ? "Unmute" : "Mute"
            onClicked: if (vr.node && vr.node.audio) vr.node.audio.muted = !vr.node.audio.muted
        }
    }

    Group {
        title: "Output"
        VolumeRow { node: p.sink; title: "Volume"; subtitle: p.label(p.sink) }
        Repeater {
            model: p.shownSinks
            SRow {
                required property var modelData
                readonly property bool active: p.sink !== null && modelData.id === p.sink.id
                clickable: !active
                icon: active ? "" : ""
                iconColor: Pal.primary
                title: p.label(modelData)
                onClicked: Pipewire.preferredDefaultAudioSink = modelData
                Text {
                    visible: parent.parent.active
                    text: "In use"; color: Pal.muted; font.family: Pal.font; font.pixelSize: Pal.fsSmall
                }
            }
        }
    }

    Group {
        title: "Input"
        VolumeRow { node: p.source; glyph: ""; title: "Microphone"; subtitle: p.label(p.source) }
        SRow {
            title: "Input level"
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 220 * Pal.ui; height: 6 * Pal.ui; radius: height / 2
                color: Qt.rgba(Pal.text.r, Pal.text.g, Pal.text.b, 0.15)
                Rectangle {
                    height: parent.height; radius: parent.radius
                    width: parent.width * Math.min(1, mic.peak)
                    color: Pal.good
                    Behavior on width { NumberAnimation { duration: 80 } }
                }
            }
            Item { width: 40 * Pal.ui + 8 * Pal.ui + 60 * Pal.ui; height: 1 }
        }
        Repeater {
            model: p.sources
            SRow {
                required property var modelData
                readonly property bool active: p.source !== null && modelData.id === p.source.id
                clickable: !active
                icon: active ? "" : ""
                iconColor: Pal.primary
                title: p.label(modelData)
                onClicked: Pipewire.preferredDefaultAudioSource = modelData
            }
        }
    }

    Group {
        title: "Apps"
        footer: "Apps playing to the output right now."
        SRow {
            visible: p.apps.length === 0
            title: "Nothing is playing"
        }
        Repeater {
            model: p.apps
            VolumeRow {
                required property var modelData
                node: modelData
                glyph: ""
                title: p.label(modelData)
                subtitle: modelData.properties["media.name"] || ""
            }
        }
    }
}
