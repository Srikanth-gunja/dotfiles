-- ─────────────────────────────────────────────────────────────────────────────
-- Keybindings — Omarchy-style
--
-- Main modifier: SUPER (Windows key)
--
-- Quick reference:
--   SUPER + RETURN        terminal          SUPER + ESC        power menu
--   SUPER + SPACE         launcher          SUPER + F          full screen
--   SUPER + SHIFT + F     file manager      SUPER + SHIFT + B  browser
--   SUPER + W / Q         close window      SUPER + T          float/tile
--   SUPER + 1…0           workspaces        SUPER + SHIFT + 1…0 move window
--   SUPER + S             scratchpad        SUPER + `          Quake console
--   SUPER + A/C/V/X       select/copy/paste/cut
--   SUPER + CTRL + L      lock              SUPER + CTRL + P   power panel
--
-- Programs used by the bindings below. Change these if you switch apps.
-- ─────────────────────────────────────────────────────────────────────────────

local mainMod      = "SUPER"
local terminal     = "foot"
local browser      = "firefox"
local fileManager  = "dolphin"
local editor       = "foot helix"

local workspaces   = require("hypr.workspaces")

local function bind(keys, description, dispatcher, options)
  local opts = options or {}
  if description then opts.description = description end
  if type(dispatcher) == "string" then
    dispatcher = hl.dsp.exec_cmd(dispatcher)
  end
  return hl.bind(keys, dispatcher, opts)
end

local function noctalia(command)
  return "noctalia msg " .. command
end

local function webapp(url)
  return browser .. " --new-window " .. url
end

-- ── Window helpers ───────────────────────────────────────────────────────────

-- Cycle dwindle → master → scrolling (and backwards with step = -1).
local layouts = { "dwindle", "master", "scrolling" }
local function cycle_layout(step)
  local current = hl.get_config("general.layout") or "dwindle"
  local index = 1
  for i, name in ipairs(layouts) do
    if name == current then index = i end
  end
  index = ((index - 1 + (step or 1)) % #layouts) + 1
  hl.config({ general = { layout = layouts[index] } })
end

-- Float + pin the active window (Omarchy's "pop out").
local function pop_out()
  local window = hl.get_active_window()
  if not window then return end
  if not window.floating then
    hl.dispatch(hl.dsp.window.float({ action = "toggle" }))
  end
  if not window.pinned then
    hl.dispatch(hl.dsp.window.pin())
  end
end

local function move_workspace_to_monitor(direction)
  local target = hl.get_monitor(direction)
  if target then
    hl.dispatch(hl.dsp.workspace.move({ monitor = target.name }))
  end
end

local function move_window_to_monitor(direction)
  local target = hl.get_monitor(direction)
  if target then
    hl.dispatch(hl.dsp.window.move({ monitor = target.name }))
  end
end

-- Send the active window to the hidden "minimized" workspace, then put focus
-- back on the workspace it came from.
local function minimize_window()
  local window = hl.get_active_window()
  local workspace = hl.get_active_workspace()
  if not window or not workspace then return end
  hl.dispatch(hl.dsp.window.move({
    workspace = "special:minimized",
    follow = false,
    window = "address:" .. window.address,
  }))
  hl.dispatch(hl.dsp.focus({ workspace = workspace.id }))
end

local function close_all_windows()
  for _, window in ipairs(hl.get_windows()) do
    hl.dispatch(hl.dsp.window.close({ window = "address:" .. window.address }))
  end
end

-- Quake console: a drop-down terminal on its own special workspace.
local function toggle_qconsole()
  local workspace = hl.get_workspace("special:qconsole")
  if not workspace or workspace.is_empty then
    hl.exec_cmd("foot -a qconsole", { workspace = "special:qconsole silent" })
  end
  hl.dispatch(hl.dsp.workspace.toggle_special("qconsole"))
end

-- ── Universal clipboard ──────────────────────────────────────────────────────
-- SUPER + C / SUPER + V / SUPER + X copy, paste and cut in any app.
-- Terminals do not use Ctrl+C / Ctrl+V / Ctrl+X (Ctrl+C would interrupt the
-- running command), so each known terminal gets its own copy/paste chord.
-- Terminals have no native cut, so SUPER + X falls back to copying there.

local function send_shortcut_once(mods, key)
  return function()
    hl.dispatch(hl.dsp.send_key_state({ mods = mods, key = key, state = "down" }))
    hl.timer(function()
      hl.dispatch(hl.dsp.send_key_state({ mods = mods, key = key, state = "up" }))
    end, { timeout = 50, type = "oneshot" })
  end
end

-- window class -> { copy = { mods, key }, paste = { mods, key } }
--
-- NOTE: letters are sent as raw XKB keycodes (code:54 = C, code:55 = V,
-- code:53 = X, code:38 = A) instead of names. Hyprland 0.57's
-- resolveKeycode() looks keys up only in the last keyboard's active layout
-- and can fail with "send_key_state: key not found" (e.g. when Noctalia's
-- virtual keyboard is the last one to send input), which made
-- SUPER+C/V/X silently do nothing. Keycodes bypass that lookup entirely.
-- These are US-layout positions; revisit if you add another layout group.
local terminal_copy_paste = {
  foot = {
    copy  = { "CTRL",       "Insert" }, -- clipboard-copy in foot.ini
    paste = { "SHIFT",      "Insert" }, -- clipboard-paste in foot.ini
  },
  kitty = {
    copy  = { "CTRL SHIFT", "code:54" },
    paste = { "CTRL SHIFT", "code:55" },
  },
  Alacritty = {
    copy  = { "CTRL SHIFT", "code:54" },
    paste = { "CTRL SHIFT", "code:55" },
  },
  alacritty = {
    copy  = { "CTRL SHIFT", "code:54" },
    paste = { "CTRL SHIFT", "code:55" },
  },
  ["com.mitchellh.ghostty"] = {
    copy  = { "CTRL SHIFT", "code:54" },
    paste = { "CTRL SHIFT", "code:55" },
  },
  ["org.wezfurlong.wezterm"] = {
    copy  = { "CTRL SHIFT", "code:54" },
    paste = { "CTRL SHIFT", "code:55" },
  },
}

local function universal_clipboard_shortcut(default_mods, default_key, action)
  return function()
    local window = hl.get_active_window()
    hl.exec_cmd(string.format("sh -c 'echo %s %s >> /tmp/opencode/clipdiag.log'", action, window and window.class or "nil"))
    local profile = window and terminal_copy_paste[window.class]
    local shortcut = profile and profile[action]

    -- Terminals cannot remove client-side selections, so "cut" degrades to
    -- "copy" instead of sending Ctrl+X (a dead readline prefix in a shell).
    if not shortcut and profile and action == "cut" then
      shortcut = profile.copy
    end

    if shortcut then
      send_shortcut_once(shortcut[1], shortcut[2])()
    else
      send_shortcut_once(default_mods, default_key)()
    end
  end
end

-- ── Applications ─────────────────────────────────────────────────────────────

bind(mainMod .. " + RETURN",       "Terminal",                  terminal)
bind(mainMod .. " + SHIFT + RETURN", "Browser",                browser)
bind(mainMod .. " + SHIFT + F",    "File manager",              fileManager)
bind(mainMod .. " + ALT + SHIFT + F", "File manager (home)",    fileManager .. " \"$HOME\"")
bind(mainMod .. " + SHIFT + B",    "Browser",                   browser)
bind(mainMod .. " + SHIFT + ALT + B", "Browser (private)",      browser .. " --private-window")
bind(mainMod .. " + SHIFT + N",    "Editor",                    editor)

-- Web apps (Firefox). Change the URLs to whatever you use.
-- bind(mainMod .. " + SHIFT + A",           "ChatGPT",        webapp("https://chatgpt.com"))
-- bind(mainMod .. " + SHIFT + ALT + A",     "Grok",           webapp("https://grok.com"))
-- bind(mainMod .. " + SHIFT + Y",           "YouTube",        webapp("https://youtube.com/"))
-- bind(mainMod .. " + SHIFT + X",           "X",              webapp("https://x.com/"))
-- bind(mainMod .. " + SHIFT + ALT + X",     "X Post",         webapp("https://x.com/compose/post"))
-- bind(mainMod .. " + SHIFT + ALT + G",     "WhatsApp",       webapp("https://web.whatsapp.com/"))
-- bind(mainMod .. " + SHIFT + CTRL + G",    "Google Messages", webapp("https://messages.google.com/web/conversations"))
-- bind(mainMod .. " + SHIFT + P",           "Google Photos",  webapp("https://photos.google.com/"))
-- bind(mainMod .. " + SHIFT + C",           "Calendar",       webapp("https://calendar.google.com/"))
-- bind(mainMod .. " + SHIFT + E",           "Email",          webapp("https://mail.google.com/"))

-- ── Tiling / windows ─────────────────────────────────────────────────────────

bind(mainMod .. " + W", "Close window", hl.dsp.window.close())
bind(mainMod .. " + Q", "Close window", hl.dsp.window.close())

bind(mainMod .. " + J", "Toggle window split", hl.dsp.layout("togglesplit"))
bind(mainMod .. " + T", "Toggle floating/tiling", hl.dsp.window.float({ action = "toggle" }))
bind(mainMod .. " + F", "Full screen", hl.dsp.window.fullscreen({ mode = "fullscreen" }))
bind(mainMod .. " + CTRL + F", "Tiled full screen", hl.dsp.window.fullscreen_state({ internal = 0, client = 2 }))
bind(mainMod .. " + ALT + F", "Full width", hl.dsp.window.fullscreen({ mode = "maximized" }))
bind(mainMod .. " + O", "Pop window out (float & pin)", pop_out)
bind("CTRL + ALT + DELETE", "Close all windows", close_all_windows)
bind(mainMod .. " + L", "Cycle workspace layout", function() cycle_layout(1) end)
bind(mainMod .. " + ALT + L", "Cycle workspace layout back", function() cycle_layout(-1) end)
bind("XF86Display", "Cycle workspace layout", function() cycle_layout(1) end)

-- Focus
bind(mainMod .. " + LEFT",  "Focus left",  hl.dsp.focus({ direction = "l" }))
bind(mainMod .. " + RIGHT", "Focus right", hl.dsp.focus({ direction = "r" }))
bind(mainMod .. " + UP",    "Focus up",    hl.dsp.focus({ direction = "u" }))
bind(mainMod .. " + DOWN",  "Focus down",  hl.dsp.focus({ direction = "d" }))

-- Workspaces 1–10 (keycodes, so they work on any layout)
for workspace = 1, 10 do
  local key = "code:" .. tostring(workspace + 9)
  bind(mainMod .. " + " .. key, "Switch to workspace " .. workspace,
       hl.dsp.focus({ workspace = workspace }))
  bind(mainMod .. " + SHIFT + " .. key, "Move window to workspace " .. workspace,
       hl.dsp.window.move({ workspace = workspace }))
  bind(mainMod .. " + SHIFT + ALT + " .. key, "Move window silently to workspace " .. workspace,
       hl.dsp.window.move({ workspace = workspace, follow = false }))
end

-- Scratchpad
bind(mainMod .. " + S", "Toggle scratchpad", hl.dsp.workspace.toggle_special("scratchpad"))
bind(mainMod .. " + ALT + S", "Move window to scratchpad",
     hl.dsp.window.move({ workspace = "special:scratchpad", follow = false }))

-- Quake console
bind(mainMod .. " + code:49", "Toggle Quake console", toggle_qconsole)
bind(mainMod .. " + SHIFT + code:49", "Move window to Quake console",
     hl.dsp.window.move({ workspace = "special:qconsole", follow = false }))

-- Minimize to a special workspace (Hyprland has no dock minimize)
bind(mainMod .. " + M", "Minimize window", minimize_window)
bind(mainMod .. " + ALT + M", "Show minimized windows",
     hl.dsp.workspace.toggle_special("minimized"))

-- Workspace navigation
-- SUPER+TAB skips empty workspaces: the five workspaces stay visible in
-- Noctalia, but keyboard cycling only stops on workspaces with a window.
bind(mainMod .. " + TAB", "Next occupied workspace", function()
  workspaces.focus_occupied(1)
end)
bind(mainMod .. " + SHIFT + TAB", "Previous occupied workspace", function()
  workspaces.focus_occupied(-1)
end)
bind(mainMod .. " + CTRL + TAB", "Former workspace", hl.dsp.focus({ workspace = "previous_per_monitor" }))

-- Move workspace / window to another monitor
bind(mainMod .. " + SHIFT + ALT + LEFT",  "Move workspace to left monitor",  function() move_workspace_to_monitor("l") end)
bind(mainMod .. " + SHIFT + ALT + RIGHT", "Move workspace to right monitor", function() move_workspace_to_monitor("r") end)
bind(mainMod .. " + SHIFT + ALT + UP",    "Move workspace to up monitor",    function() move_workspace_to_monitor("u") end)
bind(mainMod .. " + SHIFT + ALT + DOWN",  "Move workspace to down monitor",  function() move_workspace_to_monitor("d") end)

bind(mainMod .. " + SHIFT + CTRL + LEFT",  "Move window to left monitor",  function() move_window_to_monitor("l") end)
bind(mainMod .. " + SHIFT + CTRL + RIGHT", "Move window to right monitor", function() move_window_to_monitor("r") end)
bind(mainMod .. " + SHIFT + CTRL + UP",    "Move window to up monitor",    function() move_window_to_monitor("u") end)
bind(mainMod .. " + SHIFT + CTRL + DOWN",  "Move window to down monitor",  function() move_window_to_monitor("d") end)

-- Swap windows
bind(mainMod .. " + SHIFT + LEFT",  "Swap window left",  hl.dsp.window.swap({ direction = "l" }))
bind(mainMod .. " + SHIFT + RIGHT", "Swap window right", hl.dsp.window.swap({ direction = "r" }))
bind(mainMod .. " + SHIFT + UP",    "Swap window up",    hl.dsp.window.swap({ direction = "u" }))
bind(mainMod .. " + SHIFT + DOWN",  "Swap window down",  hl.dsp.window.swap({ direction = "d" }))

-- Window cycling
bind("ALT + TAB", "Focus next window", hl.dsp.window.cycle_next())
bind("ALT + SHIFT + TAB", "Focus previous window", hl.dsp.window.cycle_next({ next = false }))

-- Monitor focus
bind("CTRL + ALT + TAB", "Focus next monitor", hl.dsp.focus({ monitor = "+1" }))
bind("CTRL + ALT + SHIFT + TAB", "Focus previous monitor", hl.dsp.focus({ monitor = "-1" }))

-- Resize with - / = (code:20 / code:21)
bind(mainMod .. " + code:20", "Expand window left",  hl.dsp.window.resize({ x = -100, y = 0, relative = true }))
bind(mainMod .. " + code:21", "Shrink window left",  hl.dsp.window.resize({ x = 100, y = 0, relative = true }))
bind(mainMod .. " + SHIFT + code:20", "Shrink window up",   hl.dsp.window.resize({ x = 0, y = -100, relative = true }))
bind(mainMod .. " + SHIFT + code:21", "Expand window down", hl.dsp.window.resize({ x = 0, y = 100, relative = true }))

bind(mainMod .. " + ALT + code:20", "Expand window left a little", hl.dsp.window.resize({ x = -25, y = 0, relative = true }))
bind(mainMod .. " + ALT + code:21", "Shrink window left a little", hl.dsp.window.resize({ x = 25, y = 0, relative = true }))
bind(mainMod .. " + SHIFT + ALT + code:20", "Shrink window up a little", hl.dsp.window.resize({ x = 0, y = -25, relative = true }))
bind(mainMod .. " + SHIFT + ALT + code:21", "Expand window down a little", hl.dsp.window.resize({ x = 0, y = 25, relative = true }))

bind(mainMod .. " + CTRL + code:20", "Expand window left a lot", hl.dsp.window.resize({ x = -300, y = 0, relative = true }))
bind(mainMod .. " + CTRL + code:21", "Shrink window left a lot", hl.dsp.window.resize({ x = 300, y = 0, relative = true }))
bind(mainMod .. " + CTRL + SHIFT + code:20", "Shrink window up a lot", hl.dsp.window.resize({ x = 0, y = -300, relative = true }))
bind(mainMod .. " + CTRL + SHIFT + code:21", "Expand window down a lot", hl.dsp.window.resize({ x = 0, y = 300, relative = true }))

-- Mouse
bind(mainMod .. " + mouse_down", "Scroll to next occupied workspace", function()
  workspaces.focus_occupied(1)
end)
bind(mainMod .. " + mouse_up", "Scroll to previous occupied workspace", function()
  workspaces.focus_occupied(-1)
end)
bind(mainMod .. " + mouse:272", "Move window",   hl.dsp.window.drag(),   { mouse = true })
bind(mainMod .. " + mouse:273", "Resize window", hl.dsp.window.resize(), { mouse = true })

-- ── Window groups ────────────────────────────────────────────────────────────

bind(mainMod .. " + G", "Toggle window grouping", hl.dsp.group.toggle())
bind(mainMod .. " + ALT + G", "Move active window out of group", hl.dsp.window.move({ out_of_group = true }))

bind(mainMod .. " + ALT + LEFT",  "Move window to group on left",  hl.dsp.window.move({ into_group = "l" }))
bind(mainMod .. " + ALT + RIGHT", "Move window to group on right", hl.dsp.window.move({ into_group = "r" }))
bind(mainMod .. " + ALT + UP",    "Move window to group on top",   hl.dsp.window.move({ into_group = "u" }))
bind(mainMod .. " + ALT + DOWN",  "Move window to group on bottom", hl.dsp.window.move({ into_group = "d" }))

bind(mainMod .. " + ALT + TAB", "Next window in group", hl.dsp.group.next())
bind(mainMod .. " + ALT + SHIFT + TAB", "Previous window in group", hl.dsp.group.prev())
bind(mainMod .. " + CTRL + LEFT",  "Previous grouped window", hl.dsp.group.prev())
bind(mainMod .. " + CTRL + RIGHT", "Next grouped window", hl.dsp.group.next())
bind(mainMod .. " + ALT + mouse_down", "Next window in group", hl.dsp.group.next())
bind(mainMod .. " + ALT + mouse_up", "Previous window in group", hl.dsp.group.prev())

for index = 1, 5 do
  bind(mainMod .. " + ALT + code:" .. tostring(index + 9),
       "Switch to group window " .. index,
       hl.dsp.group.active({ index = index }))
end

-- ── Clipboard ────────────────────────────────────────────────────────────────

bind(mainMod .. " + A", "Select all", send_shortcut_once("CTRL", "code:38"))
bind(mainMod .. " + C", "Universal copy", universal_clipboard_shortcut("CTRL", "code:54", "copy"))
bind(mainMod .. " + V", "Universal paste", universal_clipboard_shortcut("CTRL", "code:55", "paste"))
bind(mainMod .. " + X", "Universal cut", universal_clipboard_shortcut("CTRL", "code:53", "cut"))
bind(mainMod .. " + CTRL + V", "Clipboard manager", noctalia("panel-toggle clipboard"))

-- ── Noctalia panels / system ─────────────────────────────────────────────────

bind(mainMod .. " + SPACE", "Launcher", noctalia("panel-toggle launcher"))
bind(mainMod .. " + ESCAPE", "Power menu", noctalia("panel-toggle session"))
bind("XF86PowerOff", "Power menu", noctalia("panel-toggle session"), { locked = true })

bind(mainMod .. " + CTRL + E", "Emojis", noctalia("panel-toggle launcher /emo"))
bind(mainMod .. " + CTRL + SPACE", "Wallpaper switcher", noctalia("panel-toggle wallpaper"))
bind(mainMod .. " + CTRL + W", "Wallpaper switcher", noctalia("panel-toggle wallpaper"))
bind(mainMod .. " + CTRL + T", "Theme settings", noctalia("settings-open appearance"))
bind(mainMod .. " + SHIFT + CTRL + SPACE", "Theme settings", noctalia("settings-open appearance"))
bind(mainMod .. " + K", "Keybindings", "foot -T Keybindings more $HOME/.config/hypr/KEYBINDINGS.md")

bind(mainMod .. " + SHIFT + SPACE", "Toggle top bar", noctalia("bar-toggle"))

bind(mainMod .. " + CTRL + A", "Audio panel", noctalia("panel-toggle control-center audio"))
bind(mainMod .. " + CTRL + B", "Bluetooth panel", noctalia("panel-toggle control-center bluetooth"))
bind(mainMod .. " + CTRL + N", "Network panel", noctalia("panel-toggle control-center network"))
bind(mainMod .. " + CTRL + ALT + D", "Calendar", noctalia("panel-toggle control-center calendar"))
bind(mainMod .. " + CTRL + D", "Display settings", noctalia("settings-open display"))
bind(mainMod .. " + CTRL + P", "Power panel", noctalia("panel-toggle session"))

bind(mainMod .. " + CTRL + I", "Toggle caffeine", noctalia("caffeine-toggle"))
bind(mainMod .. " + CTRL + L", "Lock system", noctalia("session lock"))

bind(mainMod .. " + SHIFT + T", "Activity (btop)", "foot btop")

-- Small info notifications
bind(mainMod .. " + CTRL + ALT + T", "Show time",
     "noctalia msg notification-show \"Time\" \"$(date '+%H:%M:%S %Z')\"")
bind(mainMod .. " + CTRL + ALT + B", "Show battery",
     "noctalia msg notification-show \"Battery\" \"$(cat /sys/class/power_supply/BAT*/capacity 2>/dev/null | head -n1)% ($(cat /sys/class/power_supply/BAT*/status 2>/dev/null | head -n1))\"")

-- Notifications
bind(mainMod .. " + comma", "Invoke last notification", noctalia("notification-invoke-latest"))
bind(mainMod .. " + SHIFT + comma", "Clear active notifications", noctalia("notification-clear-active"))
bind(mainMod .. " + CTRL + comma", "Toggle Do Not Disturb", noctalia("notification-dnd-toggle"))
bind(mainMod .. " + ALT + comma", "Clear notification history", noctalia("notification-clear-history"))

-- Screenshots (Noctalia)
bind("PRINT", "Screenshot region", noctalia("screenshot-region"))
bind(mainMod .. " + CTRL + ALT + C", "Screenshot region", noctalia("screenshot-region"))
bind(mainMod .. " + SHIFT + PRINT", "Screenshot fullscreen", noctalia("screenshot-fullscreen"))
bind(mainMod .. " + PRINT", "Screenshot window", noctalia("screenshot-window"))
bind(mainMod .. " + SHIFT + CTRL + ALT + C", "Annotate screenshot", noctalia("screenshot-annotate"))

-- Cursor zoom
bind(mainMod .. " + CTRL + Z", "Zoom in", function()
  local zoom = hl.get_config("cursor.zoom_factor") or 1
  hl.config({ cursor = { zoom_factor = zoom + 1 } })
end)
bind(mainMod .. " + CTRL + ALT + Z", "Reset zoom", function()
  hl.config({ cursor = { zoom_factor = 1 } })
end)

-- ── Media / hardware keys ────────────────────────────────────────────────────

bind("XF86AudioRaiseVolume", "Volume up", noctalia("volume-up"), { locked = true, repeating = true })
bind("XF86AudioLowerVolume", "Volume down", noctalia("volume-down"), { locked = true, repeating = true })
bind("XF86AudioMute", "Mute", noctalia("volume-mute"), { locked = true })
bind("XF86AudioMicMute", "Mute microphone", noctalia("mic-mute"), { locked = true })

bind("ALT + XF86AudioRaiseVolume", "Volume up precise", noctalia("volume-up 1"), { locked = true, repeating = true })
bind("ALT + XF86AudioLowerVolume", "Volume down precise", noctalia("volume-down 1"), { locked = true, repeating = true })

bind("XF86MonBrightnessUp", "Brightness up", noctalia("brightness-up"), { locked = true, repeating = true })
bind("XF86MonBrightnessDown", "Brightness down", noctalia("brightness-down"), { locked = true, repeating = true })

bind("XF86AudioNext", "Next track", noctalia("media next"), { locked = true })
bind("XF86AudioPrev", "Previous track", noctalia("media previous"), { locked = true })
bind("XF86AudioPlay", "Play/pause", noctalia("media toggle"), { locked = true })
bind("XF86AudioPause", "Play/pause", noctalia("media toggle"), { locked = true })

