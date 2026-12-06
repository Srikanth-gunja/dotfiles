-- Session startup
-- https://wiki.hypr.land/Configuring/Core/Autostart/

hl.on("hyprland.start", function()
  -- Make the systemd/D-Bus environment available to launched apps.
  hl.exec_cmd("dbus-update-activation-environment --systemd --all")

  -- Connect KWallet to the login-unlocked PAM wallet socket.
  hl.exec_cmd("/usr/lib/pam_kwallet_init")

  -- Noctalia shell (bar, launcher, panels, notifications, lock screen).
  hl.exec_cmd("noctalia")

  -- Polkit authentication agent.
  hl.exec_cmd("systemctl --user start hyprpolkitagent")
end)
