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

-- Screen order, left to right, chosen in Settings > Displays (the ← → buttons). Each setup
-- (the set of screens plugged in: home desk, office, ...) has its own order: one line per
-- setup in ~/.local/state/hypr/monitor-layouts, its screens' descriptions left to right,
-- separated by tabs. A description is make, model and serial, so a screen keeps its place
-- whatever port or cable it uses. The laptop screen behind a closed lid still counts as
-- part of its setup, so docking and undocking keep the same order. A setup with no saved
-- order keeps Hyprland's own placement. All screens sit side by side, tops aligned.
-- The rules use the port name (eDP-1, HDMI-A-1, ...) like bin/display-toggle, so they add a
-- position to its rules instead of competing with them.
local layouts_file = (os.getenv("XDG_STATE_HOME") or (os.getenv("HOME") .. "/.local/state"))
    .. "/hypr/monitor-layouts"

local function read_layouts()
    local list = {}
    local f = io.open(layouts_file, "r")
    if not f then return list end
    for line in f:lines() do
        local l = {}
        for d in line:gmatch("[^\t]+") do table.insert(l, d) end
        if #l > 0 then table.insert(list, l) end
    end
    f:close()
    return list
end

-- The saved setup the given screens belong to: the smallest one holding all of them
-- (all of them plugged in, or some hidden such as the laptop screen behind the lid)
local function find_layout(list, descs)
    local best
    for i, l in ipairs(list) do
        local has = {}
        for _, d in ipairs(l) do has[d] = true end
        local all = true
        for _, d in ipairs(descs) do if not has[d] then all = false end end
        if all and (not best or #l < #list[best]) then best = i end
    end
    return best
end

local function enabled_monitors()
    local mons = {}
    for _, m in ipairs(hl.get_monitors()) do
        if m.is_mirror then return nil end   -- mirror mode (Fn+F7): positions do not matter
        if m.enabled then table.insert(mons, m) end
    end
    return mons
end

-- Global: Settings and bin/display-toggle call it with `hyprctl eval 'monitor_arrange()'`.
-- at_load = true while this file loads (Hyprland --verify-config crashes on a timer there).
function monitor_arrange(at_load)
    local mons = enabled_monitors()
    if not mons then return end
    local descs = {}
    for _, m in ipairs(mons) do table.insert(descs, m.description) end
    local list = read_layouts()
    local i = find_layout(list, descs)
    local rank = {}
    if i then for r, d in ipairs(list[i]) do rank[d] = r end end
    table.sort(mons, function(a, b)
        local ra, rb = rank[a.description], rank[b.description]
        if ra and rb then return ra < rb end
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

-- Global: Settings saves a new left-to-right order of the screens shown now. In their saved
-- setup they take the old slots in the new order, so hidden screens keep their place.
function monitor_save_order(order)
    local list = read_layouts()
    local i = find_layout(list, order)
    if i then
        local shown, k, merged = {}, 0, {}
        for _, d in ipairs(order) do shown[d] = true end
        for _, d in ipairs(list[i]) do
            if shown[d] then k = k + 1; table.insert(merged, order[k])
            else table.insert(merged, d) end
        end
        list[i] = merged
    else
        table.insert(list, order)
    end
    os.execute("mkdir -p '" .. layouts_file:match("(.*)/") .. "'")
    local f = io.open(layouts_file, "w")
    if not f then return end
    for _, l in ipairs(list) do f:write(table.concat(l, "\t"), "\n") end
    f:close()
    monitor_arrange()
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
