// Displays: screen brightness, keyboard backlight, night light (hyprsunset), the screens in
// use and their order left to right (hypr/conf/monitor.lua), and the external monitor mode
// (bin/display-toggle: mirror / extend / off).
import QtQuick
import Quickshell
import Quickshell.Io

Page {
    id: p
    title: "Displays"

    property real brightness: 0          // 0..1
    property int kbd: -1                 // keyboard backlight 0..kbdMax, -1 = none
    property int kbdMax: 2
    property int temp: 6000              // hyprsunset temperature; >= 6000 = off
    property var monitors: []
    property string mode: ""             // display-toggle state: mirror / extend / off
    readonly property bool external: monitors.some(m => !m.name.startsWith("eDP"))
    readonly property string bin: Quickshell.env("HOME") + "/.local/bin/"

    function run(cmd) { Quickshell.execDetached(["sh", "-c", cmd]) }
    function refresh() { info.running = false; info.running = true }

    // Swap screen i with its neighbour (dir -1 = left, +1 = right): save the new order (one
    // monitor description per line, read by hypr/conf/monitor.lua) and arrange the screens.
    // Screens not shown now (laptop with the lid closed, an unplugged monitor) keep their
    // place in the saved order: the shown ones fill their old slots in the new order.
    function moveScreen(i, dir) {
        const order = p.monitors.map(m => m.description)
        const j = i + dir
        if (j < 0 || j >= order.length) return
        const t = order[i]; order[i] = order[j]; order[j] = t
        Quickshell.execDetached(["sh", "-c",
            'f="${XDG_STATE_HOME:-$HOME/.local/state}/hypr/monitor-order"; mkdir -p "${f%/*}" && ' +
            '{ cat "$f" 2>/dev/null; echo; } | awk -v new="$(printf "%s\\n" "$@")" \'' +
            'BEGIN { n = split(new, a, "\\n"); for (i = 1; i <= n; i++) if (a[i] != "") s[a[i]] = 1 } ' +
            '$0 == "" || seen[$0]++ { next } ' +
            '$0 in s { print a[++k]; next } { print } ' +
            'END { for (i = k + 1; i <= n; i++) if (a[i] != "") print a[i] }\' > "$f.new" && ' +
            'mv "$f.new" "$f" && hyprctl eval "monitor_arrange()" >/dev/null', "sh"].concat(order))
        moved.restart()
    }
    Timer { id: moved; interval: 800; onTriggered: p.refresh() }

    // Brightness is written while dragging: a short timer keeps it to ~20 writes a second
    property real wantBrightness: -1
    Timer {
        id: bTimer; interval: 50
        onTriggered: if (p.wantBrightness >= 0)
            p.run("brightnessctl -q -c backlight set " + Math.max(1, Math.round(p.wantBrightness * 100)) + "%")
    }

    Process {
        id: info
        running: true
        command: ["sh", "-c",
            "printf 'B %s\\n' \"$(brightnessctl -m -c backlight | cut -d, -f4 | tr -d %)\";" +
            "k=$(brightnessctl -m -d '*kbd_backlight*' 2>/dev/null) && printf 'K %s %s\\n' \"$(echo \"$k\" | cut -d, -f3)\" \"$(echo \"$k\" | cut -d, -f5)\";" +
            "printf 'T %s\\n' \"$(hyprctl hyprsunset temperature 2>/dev/null)\";" +
            "printf 'S %s\\n' \"$(cat \"${XDG_RUNTIME_DIR:-/tmp}/display-toggle.state\" 2>/dev/null)\";" +
            "printf 'M %s\\n' \"$(hyprctl monitors -j | jq -c '[.[] | {name, description, width, height, refreshRate, scale, x}] | sort_by(.x)')\""]
        stdout: StdioCollector {
            onStreamFinished: {
                for (const line of text.split("\n")) {
                    const k = line.charAt(0), v = line.substr(2).trim()
                    if (k === "B" && v !== "") p.brightness = (+v) / 100
                    else if (k === "K") { const f = v.split(" "); p.kbd = +f[0]; p.kbdMax = +f[1] || 2 }
                    else if (k === "T" && /^\d+$/.test(v)) p.temp = +v
                    else if (k === "S") p.mode = v
                    else if (k === "M") { try { p.monitors = JSON.parse(v) } catch (e) {} }
                }
            }
        }
    }
    Timer { interval: 3000; running: Pal.open; repeat: true; onTriggered: p.refresh() }
    onReopened: refresh()

    Group {
        title: "Brightness"
        SRow {
            icon: ""; title: "Display"
            Sld {
                anchors.verticalCenter: parent.verticalCenter
                width: 260 * Pal.ui
                value: p.brightness
                onMoved: v => { p.brightness = v; p.wantBrightness = v; bTimer.restart() }
            }
            Text {
                anchors.verticalCenter: parent.verticalCenter
                width: 40 * Pal.ui; horizontalAlignment: Text.AlignRight
                text: Math.round(p.brightness * 100) + " %"
                color: Pal.muted; font.family: Pal.font; font.pixelSize: Pal.fsSmall
            }
        }
        SRow {
            visible: p.kbd >= 0
            icon: ""; title: "Keyboard backlight"
            Seg {
                options: p.kbdMax >= 2 ? [{ key: "0", label: "Off" }, { key: "1", label: "Low" }, { key: "2", label: "High" }]
                                       : [{ key: "0", label: "Off" }, { key: "1", label: "On" }]
                current: String(p.kbd)
                onPicked: k => { p.kbd = +k; p.run("brightnessctl -q -d '*kbd_backlight*' set " + k) }
            }
        }
    }

    Group {
        title: "Night light"
        footer: "Warm colors in the evening: on by itself from 19:00 to 6:30 (hypr/hyprsunset.conf). The switch overrides it until the next change."
        SRow {
            icon: ""; title: "Night light"
            subtitle: p.temp < 6000 ? p.temp + " K" : "Off"
            Toggle {
                checked: p.temp < 6000
                onToggled: v => {
                    p.temp = v ? 4500 : 6000
                    p.run(v ? "hyprctl hyprsunset temperature 4500" : "hyprctl hyprsunset identity")
                }
            }
        }
        SRow {
            visible: p.temp < 6000
            title: "Warmth"
            Sld {
                anchors.verticalCenter: parent.verticalCenter
                width: 260 * Pal.ui
                // 6000 K (cool) .. 3000 K (warm)
                value: (6000 - p.temp) / 3000
                onMoved: v => { p.temp = Math.round((6000 - v * 3000) / 100) * 100
                                p.run("hyprctl hyprsunset temperature " + Math.min(5900, p.temp)) }
            }
            Item { width: 40 * Pal.ui; height: 1 }
        }
    }

    Group {
        title: "Screens"
        footer: p.monitors.length > 1 && p.mode !== "mirror"
                ? "Left to right, as on your desk. ← → move a screen; it keeps its place after unplugging or a restart."
                : ""
        Repeater {
            model: p.monitors
            SRow {
                id: screenRow
                required property var modelData
                required property int index
                readonly property bool canMove: p.monitors.length > 1 && p.mode !== "mirror"
                icon: modelData.name.startsWith("eDP") ? "" : ""
                title: modelData.name.startsWith("eDP") ? "Built-in display" : (modelData.description || modelData.name)
                subtitle: modelData.width + " × " + modelData.height + " · " + Math.round(modelData.refreshRate)
                          + " Hz · scale " + (+modelData.scale).toFixed(2).replace(/\.?0+$/, "") + " · " + modelData.name
                Btn {
                    visible: screenRow.canMove
                    text: "←"
                    enabled: screenRow.index > 0
                    onClicked: p.moveScreen(screenRow.index, -1)
                }
                Btn {
                    visible: screenRow.canMove
                    text: "→"
                    enabled: screenRow.index < p.monitors.length - 1
                    onClicked: p.moveScreen(screenRow.index, 1)
                }
            }
        }
    }

    Group {
        title: "External monitor"
        visible: p.external
        footer: "Also Fn+F7. Closing the lid with a monitor plugged in leaves only the monitor on."
        SRow {
            icon: ""; title: "Mode"
            Seg {
                options: [{ key: "mirror", label: "Mirror" }, { key: "extend", label: "Extend" }, { key: "off", label: "Off" }]
                current: p.mode === "" ? "extend" : p.mode
                onPicked: k => { p.mode = k; p.run("\"" + p.bin + "display-toggle\" " + k) }
            }
        }
    }
}
