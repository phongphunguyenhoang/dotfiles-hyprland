-- Fixed workspaces per screen, so a 3-finger swipe works on every screen:
--   laptop screen               1-5
--   one external monitor        6-10
--   two external monitors       6-8 on the left one, 9-10 on the right one
-- Workspace swipes stay within the screen under the cursor.
-- See https://wiki.hypr.land/Configuring/Basics/Workspace-Rules/

local PANEL = "eDP-1"

for i = 1, 5 do
    hl.workspace_rule({ workspace = tostring(i), monitor = PANEL, persistent = true, default = (i == 1) })
end

-- bin/display-toggle (Fn+F7) moves 6-10 itself while it switches modes; leave it alone then
local busy_file = (os.getenv("XDG_RUNTIME_DIR") or "/tmp") .. "/display-toggle.busy"
local function display_toggle_busy()
    local f = io.open(busy_file, "r")
    if f then f:close() return true end
    return false
end

-- External screens that show their own workspaces (not off, not mirroring), left to right
local function externals()
    local list = {}
    for _, m in ipairs(hl.get_monitors()) do
        if m.name ~= PANEL and m.enabled and not m.is_mirror then
            table.insert(list, m)
        end
    end
    table.sort(list, function(a, b) return a.x < b.x end)
    return list
end

-- Which screen each of 6-10 belongs to, from the screens plugged in right now
local function plan()
    local ext = externals()
    local owner = {}
    if #ext == 1 then
        for i = 6, 10 do owner[i] = ext[1].name end
    elseif #ext >= 2 then
        for i = 6, 8 do owner[i] = ext[1].name end
        for i = 9, 10 do owner[i] = ext[2].name end
    end
    return owner
end

-- Set the rules (new workspaces open on the right screen) and move the workspaces that
-- already exist on another screen (e.g. 9-10 were on the first monitor before the second
-- one was plugged in). Workspaces already in place are not touched.
local function assign(move)
    local owner = plan()
    for i = 6, 10 do
        if owner[i] then
            hl.workspace_rule({ workspace = tostring(i), monitor = owner[i], persistent = true,
                                default = (owner[i] ~= owner[i - 1]) })
        end
    end
    if not move then return end
    for _, ws in ipairs(hl.get_workspaces()) do
        local target = ws.id and owner[ws.id]
        if target and ws.monitor and ws.monitor.name ~= target then
            hl.dispatch(hl.dsp.workspace.move({ workspace = ws.id, monitor = target }))
        end
    end
end

-- Rules right away (screens already known at a config reload)
assign(false)

-- Global: conf/monitor.lua calls it after it rearranged the screens (Settings > Displays)
function workspaces_assign() assign(true) end

-- After a config reload (SUPER+CTRL+R also undoes a Fn+F7 mode): move what is misplaced
hl.on("config.reloaded", function()
    if not display_toggle_busy() then assign(true) end
end)

-- A screen plugged in or removed (also each screen found at start): wait a moment for the
-- screen positions to settle (conf/monitor.lua arranges them after 1 s), then share 6-10
-- out again and move what is misplaced.
-- (No timer at load or in config.reloaded: Hyprland --verify-config crashes on that.)
local function on_change()
    hl.timer(function()
        if not display_toggle_busy() then assign(true) end
    end, { timeout = 1500, type = "oneshot" })
end
hl.on("monitor.added", on_change)
hl.on("monitor.removed", on_change)

-- Swiping past the last workspace of a screen would create workspace 11, 12, ...
hl.config({ gestures = { workspace_swipe_create_new = false } })
