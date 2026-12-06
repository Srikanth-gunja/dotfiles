-- ─────────────────────────────────────────────────────────────────────────────
-- Hyprland config — Arch + Noctalia, Omarchy-style layout
--
-- Keep this entry point small. Everything lives in the modules below, so a
-- change to one area (keybinds, look, input, …) stays in its own file.
--
--   envs.lua       environment variables
--   monitors.lua   monitor layout / scaling
--   input.lua      keyboard, mouse, touchpad, gestures
--   looknfeel.lua  gaps, borders, blur, animations, layouts
--   bindings.lua   every keybinding
--   windows.lua    window rules
--   autostart.lua  session startup
--
-- Reload after editing:  hyprctl reload
-- ─────────────────────────────────────────────────────────────────────────────

local home = os.getenv("HOME") or ""
local config_home = os.getenv("XDG_CONFIG_HOME")
if not config_home or config_home == "" then
  config_home = home .. "/.config"
end

-- Hyprland keeps the Lua state between `hyprctl reload` calls. Clear our own
-- modules so edits in the split files take effect without a full restart.
for module in pairs(package.loaded) do
  if module == "hypr" or module:sub(1, 5) == "hypr." then
    package.loaded[module] = nil
  end
end

package.path = config_home .. "/?.lua;" .. package.path

require("hypr.envs")
require("hypr.monitors")
require("hypr.input")
require("hypr.looknfeel")
require("hypr.bindings")
require("hypr.windows")
require("hypr.workspaces")
require("hypr.autostart")

-- For Noctalia Color templates
require("noctalia").apply_theme()
