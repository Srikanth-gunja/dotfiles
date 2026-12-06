-- Environment variables
-- https://wiki.hypr.land/Configuring/Core/Environment-variables/

hl.env("XCURSOR_SIZE", "24")
hl.env("HYPRCURSOR_SIZE", "24")
hl.env("QT_QPA_PLATFORMTHEME", "qt6ct")
-- Hide Qt client-side title bars (Telegram's top strip with the ✕, etc.)
hl.env("QT_WAYLAND_DISABLE_WINDOWDECORATION", "1")
