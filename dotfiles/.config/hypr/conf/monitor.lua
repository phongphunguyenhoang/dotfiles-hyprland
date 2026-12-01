-- See https://wiki.hypr.land/Configuring/Basics/Monitors/
hl.monitor({
    output   = "",
    mode     = "preferred",
    position = "auto",
    scale    = 1,
})

-- Lid closed with an external monitor ("docked", see bin/display-toggle lid-close): keep the
-- laptop screen off in the rules themselves. Hyprland reloads this config on its own when a
-- sourced file changes (Matugen rewrites colors.lua on every wallpaper change); without this
-- the reload turned the laptop screen back on and display-toggle turned it off again two
-- seconds later, so the workspaces jumped to the laptop screen and back.
local function lid_is_closed()
    local f = io.open("/proc/acpi/button/lid/LID/state", "r")
    if not f then return false end
    local state = f:read("*a") or ""
    f:close()
    return state:find("closed") ~= nil
end
local function external_connected()
    for _, m in ipairs(hl.get_monitors()) do
        if m.name ~= "eDP-1" then return true end
    end
    return false
end
if lid_is_closed() and external_connected() then
    hl.monitor({ output = "eDP-1", disabled = true, mirror = "" })
end

-- bin/display-toggle (Fn+F7) turns the external monitor off and on itself and marks that
-- with this file; its own monitor events must not trigger the handlers below.
local busy_file = (os.getenv("XDG_RUNTIME_DIR") or "/tmp") .. "/display-toggle.busy"
local function display_toggle_busy()
    local f = io.open(busy_file, "r")
    if f then f:close() return true end
    return false
end

-- Safety net: when a monitor is really unplugged, make sure the laptop screen is on,
-- not mirrored and at its own resolution, so the machine never ends up without a screen.
hl.on("monitor.removed", function()
    if display_toggle_busy() then return end
    hl.monitor({
        output   = "eDP-1",
        mode     = "preferred",
        position = "auto",
        scale    = 1,
        disabled = false, -- must be explicit: Hyprland keeps the earlier disabled = true
        mirror   = "",
    })
    -- display-toggle turns damage tracking off while mirroring; back to the default
    hl.config({ debug = { damage_tracking = 2 } })
    -- the notification daemon can crash when the screen showing a notification goes away; restart it
    hl.exec_cmd("sleep 2; pgrep -x swaync >/dev/null || swaync")
    -- Unplugged while locked (e.g. lid closed at work, opened at home): the laptop screen
    -- can stay off (DPMS) and hyprlock does not redraw for the changed screen, so the lock
    -- screen is black. Turn the screens on and restart hyprlock (the session stays locked).
    hl.exec_cmd("~/.local/bin/dpms on")
    hl.exec_cmd("sleep 1; ~/.local/bin/lock-recover --if-locked")
    -- remember when it happened: a monitor that comes back within a few seconds only
    -- dropped out (some do after a mode change) and display-toggle restores its mode
    hl.exec_cmd('date +%s > "$XDG_RUNTIME_DIR/display-toggle.unplugged"')
end)

-- A monitor connected: restore the Fn+F7 mode after a short drop-out, otherwise start
-- the Fn+F7 cycle again at its first step (mirror)
hl.on("monitor.added", function()
    if display_toggle_busy() then return end
    hl.exec_cmd("sleep 1; ~/.local/bin/display-toggle replug")
end)

-- Started or config reloaded with the lid closed and an external monitor plugged in:
-- turn the laptop screen off again (bin/display-toggle lid-check; does nothing otherwise)
local function lid_check() hl.exec_cmd("sleep 2; ~/.local/bin/display-toggle lid-check") end
hl.on("hyprland.start", lid_check)
hl.on("config.reloaded", lid_check)

-- Screen order, left to right, chosen in Settings > Displays (the ← → buttons): one monitor
-- description per line (make, model and serial, so a screen keeps its place whatever port
-- or cable it uses) in ~/.local/state/hypr/monitor-order. Screens not listed there go after
-- the listed ones, in their current order. All screens sit side by side, tops aligned.
-- The rules use the port name (eDP-1, HDMI-A-1, ...) like bin/display-toggle, so they add a
-- position to its rules instead of competing with them.
local order_file = (os.getenv("XDG_STATE_HOME") or (os.getenv("HOME") .. "/.local/state"))
    .. "/hypr/monitor-order"

local function read_order()
    local rank, i = {}, 0
    local f = io.open(order_file, "r")
    if not f then return rank end
    for line in f:lines() do
        if line ~= "" and not rank[line] then i = i + 1; rank[line] = i end
    end
    f:close()
    return rank
end

-- Global: Settings and bin/display-toggle call it with `hyprctl eval 'monitor_arrange()'`.
-- at_load = true while this file loads (Hyprland --verify-config crashes on a timer there).
function monitor_arrange(at_load)
    local mons = {}
    for _, m in ipairs(hl.get_monitors()) do
        if m.is_mirror then return end   -- mirror mode (Fn+F7): positions do not matter
        if m.enabled then table.insert(mons, m) end
    end
    local rank = read_order()
    table.sort(mons, function(a, b)
        local ra, rb = rank[a.description], rank[b.description]
        if ra and rb then return ra < rb end
        if ra or rb then return ra ~= nil end   -- listed screens first
        return a.x < b.x
    end)
    local x = 0
    for _, m in ipairs(mons) do
        hl.monitor({ output = m.name, mode = "preferred", position = x .. "x0", scale = 1 })
        x = x + math.floor(m.width / m.scale + 0.5)
    end
    -- Workspaces 6-10 follow the external screens from left to right (conf/workspaces.lua);
    -- give the new positions a moment to apply first
    if not at_load and workspaces_assign then
        hl.timer(workspaces_assign, { timeout = 300, type = "oneshot" })
    end
end

-- At load (start and every config reload) the rules must already carry the positions, or
-- the catch-all rule above ("auto") would shuffle the screens for a moment
monitor_arrange(true)

-- A screen plugged in or removed: arrange again once it has settled
local function arrange_later()
    hl.timer(function()
        if not display_toggle_busy() then monitor_arrange() end
    end, { timeout = 1000, type = "oneshot" })
end
hl.on("monitor.added", arrange_later)
hl.on("monitor.removed", arrange_later)
