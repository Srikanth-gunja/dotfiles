-- Look and feel: gaps, borders, blur, shadows, animations, layouts
-- https://wiki.hypr.land/Configuring/Core/Config-options/

local active_border = { colors = { "rgba(33ccffee)", "rgba(00ff99ee)" }, angle = 45 }
local inactive_border = "rgba(595959aa)"

hl.config({
  general = {
    gaps_in  = 2,
    gaps_out = 2,

    border_size = 2,

    col = {
      active_border   = active_border,
      inactive_border = inactive_border,
    },

    -- Resize windows by dragging their borders/gaps.
    resize_on_border = true,

    -- Widen the invisible grab zone around borders so edges are easy to hit,
    -- and show the resize cursor when hovering them.
    extend_border_grab_area = 15,
    hover_icon_on_border    = true,

    -- See https://wiki.hypr.land/Configuring/Extra/Tearing/ before enabling.
    allow_tearing = false,

    layout = "dwindle",
  },

  decoration = {
    rounding       = 1,
    rounding_power = 2,

    active_opacity   = 0.90,
    inactive_opacity = 0.82,

    shadow = {
      enabled      = true,
      range        = 4,
      render_power = 3,
      color        = 0xee1a1a1a,
    },

    blur = {
      enabled  = false,
      size     = 8,
      passes   = 3,
      vibrancy = 0.1696,
    },
  },

  animations = {
    enabled = true,
  },

  dwindle = {
    preserve_split = true,
  },

  master = {
    new_status = "master",
  },

  scrolling = {
    -- Wider columns keep the focused window prominent while adjacent
    -- windows remain visible for the scrolling overview.
    column_width = 0.9,
    follow_focus = true,
    fullscreen_on_one_column = true,
  },

  misc = {
    -- Do not paint Hyprland's stock wall{0,1,2}.png behind Noctalia's
    -- wallpaper; that image is what flashed at login. `background_color`
    -- is shown only for the moment before Noctalia maps its layer.
    disable_hyprland_logo    = true,
    background_color         = 0xff101010,
    disable_splash_rendering = true,
  },

  layers = {
    allow_new_top_layers_over_existing_fullscreen = true,
  },

  binds = {
    hide_special_on_workspace_change = true,
  },

  group = {
    col = {
      border_active   = active_border,
      border_inactive = inactive_border,
    },

    groupbar = {
      font_size           = 12,
      font_family         = "monospace",
      font_weight_active  = "ultraheavy",
      font_weight_inactive = "normal",
      indicator_height    = 1,
      indicator_gap       = 5,
      height              = 22,
      gaps_in             = 5,
      gaps_out            = 0,
      text_color          = "rgb(ffffff)",
      text_color_inactive = "rgba(ffffff90)",
      col = {
        active   = "rgba(00000040)",
        inactive = "rgba(00000020)",
      },
      gradients         = true,
      gradient_rounding = 0,
      gradient_round_only_edges = false,
    },
  },
})

-- Curves
hl.curve("easeOutQuint",   { type = "bezier", points = { { 0.23, 1 },    { 0.32, 1 }    } })
hl.curve("easeInOutCubic", { type = "bezier", points = { { 0.65, 0.05 }, { 0.36, 1 }    } })
hl.curve("linear",         { type = "bezier", points = { { 0, 0 },       { 1, 1 }       } })
hl.curve("almostLinear",   { type = "bezier", points = { { 0.5, 0.5 },   { 0.75, 1 }    } })
hl.curve("quick",          { type = "bezier", points = { { 0.15, 0 },    { 0.1, 1 }     } })
hl.curve("easy",           { type = "spring", mass = 1, stiffness = 238.1191, damping = 24.21279333 })

-- Animations
hl.animation({ leaf = "global",        enabled = true, speed = 10,   bezier = "default" })
hl.animation({ leaf = "border",        enabled = true, speed = 5.39, bezier = "easeOutQuint" })
hl.animation({ leaf = "windows",       enabled = true, speed = 4.79, spring = "easy" })
hl.animation({ leaf = "windowsIn",     enabled = true, speed = 4.1,  spring = "easy",   style = "popin 87%" })
hl.animation({ leaf = "windowsOut",    enabled = true, speed = 1.49, bezier = "linear", style = "popin 87%" })
hl.animation({ leaf = "fadeIn",        enabled = true, speed = 1.73, bezier = "almostLinear" })
hl.animation({ leaf = "fadeOut",       enabled = true, speed = 1.46, bezier = "almostLinear" })
hl.animation({ leaf = "fade",          enabled = true, speed = 3.03, bezier = "quick" })
hl.animation({ leaf = "layers",        enabled = true, speed = 3.81, bezier = "easeOutQuint" })
hl.animation({ leaf = "layersIn",      enabled = true, speed = 4,    bezier = "easeOutQuint", style = "fade" })
hl.animation({ leaf = "layersOut",     enabled = true, speed = 1.5,  bezier = "linear",       style = "fade" })
hl.animation({ leaf = "fadeLayersIn",  enabled = true, speed = 1.79, bezier = "almostLinear" })
hl.animation({ leaf = "fadeLayersOut", enabled = true, speed = 1.39, bezier = "almostLinear" })
hl.animation({ leaf = "workspaces",    enabled = true, speed = 1.94, bezier = "almostLinear", style = "fade" })
hl.animation({ leaf = "workspacesIn",  enabled = true, speed = 1.21, bezier = "almostLinear", style = "fade" })
hl.animation({ leaf = "workspacesOut", enabled = true, speed = 1.94, bezier = "almostLinear", style = "fade" })
hl.animation({ leaf = "zoomFactor",    enabled = true, speed = 7,    bezier = "quick" })
