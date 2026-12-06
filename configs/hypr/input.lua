-- Input: keyboard, mouse, touchpad, gestures
-- https://wiki.hypr.land/Configuring/Core/Input/

hl.config({
  input = {
    kb_layout  = "us",
    kb_variant = "",
    kb_model   = "",
    kb_options = "",
    kb_rules   = "",

    follow_mouse = 1,
    sensitivity  = 0, -- -1.0 … 1.0

    touchpad = {
      natural_scroll = false,
    },
  },
})

-- Three-finger horizontal swipe switches between occupied workspaces. The five
-- fixed workspaces stay visible in Noctalia, but empty ones are skipped.
local workspaces = require("hypr.workspaces")
local swipe_dx = 0

hl.gesture({
  fingers   = 3,
  direction = "horizontal",
  action    = {
    start = function(e)
      swipe_dx = e.delta and e.delta.x or 0
    end,
    update = function(e)
      if e.delta then
        swipe_dx = swipe_dx + e.delta.x
      end
    end,
    finish = function(e)
      local dx = swipe_dx
      swipe_dx = 0

      if e.cancelled then
        return
      end

      local distance = hl.get_config("gestures:workspace_swipe_distance") or 300
      local ratio = hl.get_config("gestures:workspace_swipe_cancel_ratio") or 0.5
      if math.abs(dx) < distance * ratio then
        return
      end

      -- Match the compositor's workspace_swipe_invert setting: swiping left
      -- goes to the next workspace, swiping right goes to the previous one.
      local invert = hl.get_config("gestures:workspace_swipe_invert")
      if invert == nil then
        invert = true
      end
      local logical_delta = invert and -dx or dx
      workspaces.focus_occupied(logical_delta > 0 and 1 or -1)
    end,
  },
})

-- Per-device overrides. Find device names with: hyprctl devices
-- hl.device({ name = "your-device", sensitivity = -0.5 })
