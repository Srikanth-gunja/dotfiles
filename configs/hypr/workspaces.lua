-- Fixed persistent workspaces
-- https://wiki.hypr.land/Configuring/Core/Rules/Workspace-rules/
--
-- Keeps workspaces 1-5 alive on the laptop display even when they contain no
-- windows. Persistent workspaces still show up in `hyprctl workspaces` and in
-- shell workspace widgets while empty.

local FIXED_WORKSPACE_COUNT = 5

for workspace = 1, FIXED_WORKSPACE_COUNT do
  hl.workspace_rule({
    workspace  = tostring(workspace),
    monitor    = "eDP-1",
    persistent = true,
  })
end

-- Focus the next/previous fixed workspace that actually has a window. Empty
-- workspaces stay visible in Noctalia, but keyboard/scroll/swipe navigation
-- skips them.
local function focus_occupied(direction)
  local current = hl.get_active_workspace()
  local current_id = current and current.id or 0

  local occupied = {}
  for id = 1, FIXED_WORKSPACE_COUNT do
    local workspace = hl.get_workspace(id)
    if workspace and not workspace.is_empty then
      occupied[#occupied + 1] = id
    end
  end

  if #occupied == 0 then
    return
  end

  local target_id
  if direction > 0 then
    for _, id in ipairs(occupied) do
      if id > current_id then
        target_id = id
        break
      end
    end
    target_id = target_id or occupied[1]
  else
    for i = #occupied, 1, -1 do
      if occupied[i] < current_id then
        target_id = occupied[i]
        break
      end
    end
    target_id = target_id or occupied[#occupied]
  end

  if target_id then
    hl.dispatch(hl.dsp.focus({ workspace = target_id }))
  end
end

return {
  focus_occupied = focus_occupied,
}
