-- Monitor layout
-- https://wiki.hypr.land/Configuring/Core/Monitors/
--
-- List current monitors and supported modes with:
--   hyprctl monitors all

hl.monitor({
  output   = "eDP-1",
  mode     = "1920x1080@144",
  position = "0x0",
  scale    = "1.25",
})
