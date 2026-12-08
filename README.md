# dotfiles — Arch + Hyprland + Noctalia

Personal Arch Linux desktop, reproducible on a fresh machine. The live config
files in `$HOME` are symlinks into this repo, so editing a config and editing
the repo are the same action.

```
Arch Linux
├── Hyprland (Lua config)          configs/hypr/
├── Noctalia shell                 configs/noctalia/
├── foot terminal                  configs/foot/
├── fish + starship                configs/fish/, configs/starship/
├── Helix editor                   helix_configs/
└── wallpapers                     wallpapers/
```

## Quick start

```sh
git clone https://github.com/Srikanth-gunja/dotfiles.git ~/dotfiles
cd ~/dotfiles
./install.sh
```

Run as your normal user, never as root. The installer uses `sudo` where it
needs to and asks before every step.

If a step fails you get **Retry / Skip / Abort**. Completed steps are
remembered in `~/.local/state/dotfiles-install/state`, so re-running the same
command continues where you stopped. Nothing needs to be “undone” first; every
step is idempotent.

```sh
./install.sh --list                 # show the ordered steps
./install.sh --dry-run              # print what it would do
./install.sh --yes                  # unattended (never reboots by itself)
./install.sh --yes --reboot         # unattended and reboot at the end
./install.sh --only theme,link      # redo only specific steps
./install.sh --from keyring         # resume from a step
./install.sh --fresh                # ignore saved progress
```

The full transcript is written to
`~/.local/state/dotfiles-install/install-<timestamp>.log`.

## Install order

The installer runs these steps in order. The numbered scripts in `scripts/`
match the system-level steps.

| # | Step | What it does | Script |
|---|------|--------------|--------|
| 1 | System upgrade | `pacman -Syu` | — |
| 2 | Official packages | Wayland, Hyprland, Noctalia, apps, fonts, theming, keyring | — |
| 3 | Build yay | Clone the AUR package and `makepkg -si` | — |
| 4 | AUR packages | `qt6ct-kde`, `qt5ct-kde` | — |
| 5 | Fonts and theme | Iosevka Nerd Font 12, adw-gtk3, Papirus, `gsettings` | — |
| 6 | Link dotfiles | Symlink configs into `$HOME` | `configs/link.sh` |
| 7 | Apply fonts everywhere | Iosevka Nerd Font 12 in GTK, Qt, xsettingsd, foot, kitty | `scripts/26-set-app-fonts.sh` |
| 8 | Quiet boot | Hide kernel/systemd console text | `scripts/10-quiet-boot.sh` |
| 9 | No wallpaper flash | Disable Hyprland `wall0/1/2.png` + splash | `scripts/20-hyprland-no-wallpaper-flash.sh` |
| 10 | Noctalia wallpaper | Point Noctalia at `dotfiles/wallpapers/Claude-*.jpg` | `scripts/25-set-noctalia-wallpaper.sh` |
| 11 | Keyring | KWallet + PAM unlock for clipboard/notification history | `scripts/30-setup-keyring.sh` |
| 12 | Noctalia greeter | greetd + noctalia-greeter, disable other DMs | `scripts/40-set-noctalia-greeter.sh` |
| 13 | Quiet Hyprland | Redirect session output, set greeter default | `scripts/50-hyprland-quiet.sh` |
| 14 | fish shell | `chsh -s /usr/bin/fish` | — |
| 15 | Services | NetworkManager and Bluetooth | — |
| 16 | Verify | Commands, packages, links, wallpaper, greetd | — |

Each system script also works standalone; they all support `--dry-run`
(except the keyring script, which is driven by the installer in
`--no-wallet --no-boot` mode).

## What gets installed

Official repositories:

- Wayland: `wayland`, `wayland-protocols`, `xorg-xwayland`
- Portals: `xdg-desktop-portal`, `xdg-desktop-portal-hyprland`
- Compositor: `hyprland`, `uwsm`, `qt5-wayland`, `qt6-wayland`
- Graphics tools: `vulkan-tools`, `mesa-utils`
- Terminal/file viewer: `foot`, `gwenview`
- Shell/editor: `fish`, `helix`
- Shell/greeter: `noctalia`, `noctalia-greeter`, `greetd`
- Apps: `firefox`, `qbittorrent`, `discord`, `telegram-desktop`, `opencode`, `btop`
- Fonts: `ttf-iosevka-nerd`, `ttf-jetbrains-mono-nerd`, `noto-fonts-emoji`,
  `ttf-nerd-fonts-symbols`
- Theming: `polkit`, `hyprpolkitagent`, `adw-gtk-theme`, `nwg-look`,
  `papirus-icon-theme`, `kvantum`, `breeze`, `breeze-gtk`
- Keyring: `kwallet`, `kwallet-pam`, `kwalletmanager`, `libsecret`
- Base desktop: `pipewire`, `pipewire-pulse`, `wireplumber`, `networkmanager`,
  `bluez`, `bluez-utils`, `dconf`

AUR (built with `yay`):

- `qt6ct-kde`, `qt5ct-kde` — the KDE-patched Qt configuration tools.
- `luciole-git` — native Wayland file manager (default file manager).

`yay` itself is built from source, not pulled from a prebuilt binary.

## Dotfile links

`configs/link.sh` is idempotent. On the first run it moves a real config into
the repo; when the repo already has a config, the live path is backed up as
`<path>.bak.<timestamp>` and then replaced with a symlink. Nothing is silently
deleted.

| App | Real location | Link in `$HOME` |
|-----|---------------|-----------------|
| fish | `configs/fish/` | `~/.config/fish` |
| foot | `configs/foot/` | `~/.config/foot` |
| Hyprland | `configs/hypr/` | `~/.config/hypr` |
| Noctalia | `configs/noctalia/` | `~/.config/noctalia` |
| Helix | `helix_configs/` | `~/.config/helix` |
| starship | `configs/starship/starship.toml` | `~/.config/starship.toml` |
| Noctalia GUI state | `configs/noctalia/.state/settings.toml` | `~/.local/state/noctalia/settings.toml` |
| Noctalia UI state | `configs/noctalia/.state/state.toml` | `~/.local/state/noctalia/state.toml` |

Run it manually whenever you need to recreate the links:

```sh
~/dotfiles/configs/link.sh
~/dotfiles/configs/link.sh --dry-run
```

## Wallpaper

The wallpaper lives in the repo:

```
wallpapers/Claude-Joseph_Vernet_-_A_Shipwreck_in_Stormy_Seas_(Tempête)_-_c_1773_-_National_Gallery_UK.jpg
```

Noctalia stores absolute paths, so `scripts/25-set-noctalia-wallpaper.sh`
rewrites the wallpaper, lockscreen and avatar paths to the current machine's
`~/dotfiles/wallpapers/...`. It updates both the declarative config and the
GUI-managed state, validates the result, and applies it live if Noctalia is
running. Re-run it after moving the repo:

```sh
~/dotfiles/scripts/25-set-noctalia-wallpaper.sh
```

If the greeter should show the same wallpaper and palette:

```sh
noctalia msg greeter-sync
```

## Keyring, clipboard and notification history

Noctalia keeps clipboard and notification history in
`~/.local/state/noctalia/`. The history is encrypted with the Secret Service.
This setup uses KWallet so it can be unlocked by PAM at login:

- `~/.config/kwalletrc` selects `kdewallet` and enables the Secret Service API.
- `~/.local/share/dbus-1/services/org.freedesktop.secrets.service` points at
  `/usr/bin/ksecretd`.
- `/etc/pam.d/greetd` gets `pam_kwallet5` with `force_run` and
  `kwalletd=/usr/bin/ksecretd`.
- `configs/hypr/autostart.lua` runs `/usr/lib/pam_kwallet_init` at session start.

The installer configures all of that **without** creating the wallet, because a
fresh install has no graphical session yet. On the first login:

1. Open **KWalletManager**.
2. **Wallet → New Wallet**, name `kdewallet`.
3. Encryption: **Blowfish (classic)**.
4. Password: the **same password you use at the login screen**.
5. Run `noctalia msg config-reload`, then reboot once.

Verify after the next login:

```sh
busctl --user list | grep org.freedesktop.secrets
notify-send -a TestApp "test" "history check"
```

The notification history file should survive a reboot.

## Boot, login and logout flow

```
power on
  → bootloader / kernel (quiet)
  → greetd
  → noctalia-greeter (login screen)
  → successful login
  → greetd stops the greeter
  → Hyprland starts through /usr/local/bin/start-hyprland-quiet
  → Noctalia shell draws the wallpaper
  → on logout or reboot, greetd starts the greeter again
```

The greeter is a separate wlroots session; it is not drawn over the desktop.
“Hiding” it after login is simply greetd replacing it with your Hyprland
session. If you ever see the greeter behind Hyprland, the session handoff
failed — check `journalctl -b | grep -i greetd` and
`/usr/bin/noctalia-greeter-session`.

The two flash/quiet fixes are independent:

- `10-quiet-boot.sh` hides kernel/systemd console text.
- `20-hyprland-no-wallpaper-flash.sh` disables Hyprland's built-in
  `wall0/1/2.png` and splash, so Noctalia's wallpaper appears without a flash.
- `50-hyprland-quiet.sh` redirects `start-hyprland` output to
  `~/.cache/start-hyprland.log` and makes **Hyprland (quiet)** the greeter's
  default session.

## Verify after the first login

```sh
hyprctl monitors
hyprctl configerrors
noctalia config validate ~/.config/noctalia/noctalia-config.toml
systemctl is-enabled greetd
readlink -f /etc/systemd/system/display-manager.service
fc-list | grep -i 'Iosevka Nerd Font'
gsettings get org.gnome.desktop.interface font-name
```

Expected:

- `hyprctl monitors` lists your display.
- `display-manager.service` resolves to `greetd.service`.
- The font is `Iosevka Nerd Font 12` (monospace: `Iosevka Nerd Font Mono 12`).
- No error overlay from Hyprland.

If Noctalia generated fresh Qt configs during the first login (so the installer
had nothing to patch yet), re-apply them once:

```sh
~/dotfiles/scripts/26-set-app-fonts.sh
```

Log out and back in (or restart Qt apps) for `qt5ct`/`qt6ct` to pick it up.

## Troubleshooting

**A step failed.** Re-run the installer. Completed steps are remembered; the
failed step is retried. Use `--only <id>` to retry one step, or `--fresh` to
start over.

**Noctalia greeter does not appear.** Check:

```sh
systemctl status greetd
cat /etc/greetd/config.toml
journalctl -b | grep -i greetd
```

**The old login manager still appears.** The greeter script disables
`sddm`, `gdm`, `lightdm`, `ly`, `lxdm`, `slim`, `xdm` and
`cosmic-greeter`. Re-run:

```sh
~/dotfiles/scripts/40-set-noctalia-greeter.sh --system-setup
```

**The wallpaper still points at `~/Pictures`.** Re-run
`scripts/25-set-noctalia-wallpaper.sh`, then `noctalia msg greeter-sync`.

**Clipboard history disappears after reboot.** KWallet was not unlocked by
PAM. Confirm the wallet password matches the login password, then:

```sh
journalctl -b | grep pam_kwallet5
~/dotfiles/scripts/30-setup-keyring.sh
```

**yay fails to build.** Install `base-devel` and `git`, then re-run
`./install.sh --only yay`.

**Monitor name is wrong.** Edit `configs/hypr/monitors.lua`; `eDP-1` is the
laptop panel on the machine this repo was captured from.

## Backups and rollback

- `configs/link.sh` backs up replaced live paths as `<path>.bak.<timestamp>`.
- `10-quiet-boot.sh`, `20-hyprland-no-wallpaper-flash.sh`,
  `30-setup-keyring.sh`, `40-set-noctalia-greeter.sh` and
  `50-hyprland-quiet.sh` back up every file they edit (usually next to the
  file, with a timestamp).
- Wallpaper edits are backed up under
  `~/.local/state/dotfiles-install/backups/`.
- Installer state and logs live in `~/.local/state/dotfiles-install/`.

## Repository layout

```
dotfiles/
├── install.sh                 # main installer
├── lib/common.sh              # prompts, logging, retry, state
├── configs/
│   ├── fish/ foot/ hypr/ noctalia/ starship/
│   └── link.sh                # recreate symlinks
├── scripts/
│   ├── 10-quiet-boot.sh
│   ├── 20-hyprland-no-wallpaper-flash.sh
│   ├── 25-set-noctalia-wallpaper.sh
│   ├── 26-set-app-fonts.sh
│   ├── 30-setup-keyring.sh
│   ├── 40-set-noctalia-greeter.sh
│   └── 50-hyprland-quiet.sh
├── helix_configs/
├── nvim/
├── firefox/
└── wallpapers/
```
