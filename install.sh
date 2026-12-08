#!/usr/bin/env bash
# install.sh — reproduce this Arch + Hyprland + Noctalia machine from dotfiles.
#
# Run as your normal user (not root), from anywhere:
#
#   git clone https://github.com/Srikanth-gunja/dotfiles.git ~/dotfiles
#   ~/dotfiles/install.sh
#
# The installer is deliberately chatty and asks before every step. If a step
# fails it offers Retry / Skip / Abort, and completed steps are remembered so
# you can simply run it again to continue.
#
# Common options:
#   --yes              accept every prompt (still no reboot)
#   --reboot           allow the final reboot step to run with --yes
#   --dry-run          print the plan/commands without changing anything
#   --fresh            ignore saved progress
#   --only ID[,ID]     run only these steps (forces them to run)
#   --from ID          start at this step (earlier steps are skipped)
#   --list             show the step list and exit
#   --skip-upgrade     do not run pacman -Syu
#   --no-reboot        never reboot automatically
#
# Logs: ~/.local/state/dotfiles-install/install-<timestamp>.log
# State: ~/.local/state/dotfiles-install/state

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DOTFILES="$ROOT"

# shellcheck source=lib/common.sh
. "$ROOT/lib/common.sh"

ASSUME_YES=0
DRY_RUN=0
FRESH=0
NO_REBOOT=0
REBOOT_OK=0
SKIP_UPGRADE=0
LIST_ONLY=0
ONLY=""
FROM_ID=""
LOG_FILE=""

usage() {
  awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "$0"
  exit 0
}

while [ $# -gt 0 ]; do
  case "$1" in
    -y|--yes)        ASSUME_YES=1 ;;
    -n|--dry-run)    DRY_RUN=1 ;;
    --fresh)         FRESH=1 ;;
    --no-reboot)     NO_REBOOT=1 ;;
    --reboot)        REBOOT_OK=1 ;;
    --skip-upgrade)  SKIP_UPGRADE=1 ;;
    --list)          LIST_ONLY=1 ;;
    --only)
      [ $# -ge 2 ] || die "--only needs a comma-separated step list"
      ONLY="$2"
      shift
      ;;
    --from)
      [ $# -ge 2 ] || die "--from needs a step id"
      FROM_ID="$2"
      shift
      ;;
    -h|--help) usage ;;
    *) die "Unknown argument: $1 (try --help)" ;;
  esac
  shift
done

# Must run as the real user so dotfiles and KWallet belong to that user.
if [ "$(id -u)" -eq 0 ]; then
  if [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != "root" ] && command -v sudo >/dev/null 2>&1; then
    exec sudo -u "$SUDO_USER" -H -- bash "$ROOT/install.sh" "$@"
  fi
  die "Run this as your normal user, not root."
fi

if [ "$(uname -m)" != "x86_64" ]; then
  warn "This dotfiles set targets x86_64 Arch; detected $(uname -m). AUR/Qt packages may differ."
fi

if ! is_arch; then
  die "This installer targets Arch Linux (pacman). Detected a different distribution."
fi

# ---------------------------------------------------------------- package lists
# Everything the user asked for, plus the small set of packages a fresh
# Wayland desktop needs to be usable (audio, network, icons, keyring).
BASE_PACKAGES=(
  # build tools for yay / AUR
  base-devel git

  # Wayland / XWayland / portals
  wayland wayland-protocols xorg-xwayland
  xdg-desktop-portal xdg-desktop-portal-hyprland xdg-desktop-portal-gtk
  qt5-wayland qt6-wayland

  # compositor
  hyprland uwsm

  # GPU inspection / Vulkan
  vulkan-tools mesa-utils

  # terminal + viewer (file manager luciole-git comes from the AUR below)
  foot gwenview

  # shell / editor
  fish helix

  # desktop shell + login greeter
  noctalia noctalia-greeter greetd

  # browser / apps
  firefox qbittorrent discord telegram-desktop opencode btop

  # fonts
  noto-fonts-emoji ttf-jetbrains-mono-nerd ttf-iosevka-nerd ttf-nerd-fonts-symbols

  # polkit agent, theming tools
  polkit hyprpolkitagent
  adw-gtk-theme nwg-look papirus-icon-theme
  kvantum breeze breeze-gtk

  # Qt/GTK configuration utilities
  # (qt6ct-kde and qt5ct-kde are AUR packages; installed in the next step)
  dconf

  # KWallet / Secret Service: keeps Noctalia clipboard + notification history
  kwallet kwallet-pam kwalletmanager libsecret python

  # audio + network + bluetooth
  pipewire pipewire-pulse wireplumber
  networkmanager bluez bluez-utils
)

AUR_PACKAGES=(qt6ct-kde qt5ct-kde luciole-git)

# ---------------------------------------------------------------- helpers
sudo_ready() {
  if [ "$DRY_RUN" -eq 1 ]; then
    say "would prompt for sudo once"
    return 0
  fi
  command -v sudo >/dev/null 2>&1 || die "sudo is required."
  sudo -v || die "sudo authentication failed."
}

pkg_list() {
  printf '  '
  printf '%s ' "$@"
  printf '\n'
}

pkg_install() {
  local -a pkgs=("$@")
  say "Installing ${#pkgs[@]} packages:"
  pkg_list "${pkgs[@]}"
  run_sudo pacman -S --needed --noconfirm "${pkgs[@]}"
}

pkg_installed() {
  pacman -Q "$1" >/dev/null 2>&1
}

run_script_dry_aware() { # run_script_dry_aware <script> [args...]
  local script="$1"
  shift
  [ -x "$script" ] || die "Script is not executable: $script"
  if [ "$DRY_RUN" -eq 1 ]; then
    "$script" "$@" --dry-run
    return 0
  fi
  "$script" "$@"
}

gs_set() {
  local schema="$1" key="$2" value="$3"
  if ! gsettings list-schemas 2>/dev/null | grep -qx "$schema"; then
    warn "GSettings schema missing: $schema (skipping $key)"
    return 0
  fi
  run gsettings set "$schema" "$key" "$value"
}

# ---------------------------------------------------------------- steps
step_upgrade() {
  if [ "$SKIP_UPGRADE" -eq 1 ]; then
    warn "Skipping pacman -Syu (--skip-upgrade)."
    return 0
  fi
  say "A full upgrade avoids partial-upgrade breakage on Arch."
  run_sudo pacman -Syu --noconfirm
}

step_packages() {
  pkg_install "${BASE_PACKAGES[@]}"
}

step_yay() {
  if command -v yay >/dev/null 2>&1; then
    say "yay is already installed: $(yay --version | head -n 1)"
    return 0
  fi
  local tmp
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/yay-build.XXXXXX")"
  say "Building yay from source in $tmp"
  if ! run git clone --depth=1 https://aur.archlinux.org/yay.git "$tmp/yay"; then
    rm -rf "$tmp"
    return 1
  fi
  if ! ( cd "$tmp/yay" && run makepkg -si --noconfirm ); then
    warn "yay build failed; the partial clone is left at $tmp/yay for inspection."
    return 1
  fi
  rm -rf "$tmp"
  require_cmd yay
  say "Installed $(yay --version | head -n 1)"
}

step_aur() {
  require_cmd yay
  # yay -S with --noconfirm will replace an official qt6ct/qt5ct with the
  # -kde variants when needed. Remove them first so the conflict prompts are
  # deterministic on a fresh machine.
  if pkg_installed qt6ct && ! pkg_installed qt6ct-kde; then
    warn "Removing official qt6ct/qt5ct before installing the -kde variants."
    pkg_installed qt6ct && run_sudo pacman -Rns --noconfirm qt6ct || true
    pkg_installed qt5ct && run_sudo pacman -Rns --noconfirm qt5ct || true
  fi
  run yay -S --needed --noconfirm --answerclean None --answerdiff None \
    --answeredit None --answerupgrade None "${AUR_PACKAGES[@]}"
  pkg_installed qt6ct-kde || die "qt6ct-kde did not install."
  pkg_installed qt5ct-kde || die "qt5ct-kde did not install."
}

step_theme() {
  say "Setting the Iosevka Nerd Font + adw-gtk3 + Papirus look."
  gs_set org.gnome.desktop.interface font-name "Iosevka Nerd Font 12"
  gs_set org.gnome.desktop.interface document-font-name "Iosevka Nerd Font 12"
  gs_set org.gnome.desktop.interface monospace-font-name "Iosevka Nerd Font Mono 12"
  gs_set org.gnome.desktop.interface gtk-theme "adw-gtk3-dark"
  gs_set org.gnome.desktop.interface icon-theme "Papirus-Dark"
  gs_set org.gnome.desktop.interface color-scheme "prefer-dark"
  gs_set org.gnome.desktop.interface cursor-theme "default"
  gs_set org.gnome.desktop.interface cursor-size 24
  gs_set org.gnome.desktop.interface font-antialiasing "grayscale"
  gs_set org.gnome.desktop.interface font-hinting "slight"
  gs_set org.gnome.desktop.interface font-rgba-order "rgb"

  write_if_missing "$HOME/.config/gtk-3.0/settings.ini" <<'EOF'
[Settings]
gtk-theme-name=adw-gtk3-dark
gtk-icon-theme-name=Papirus-Dark
gtk-font-name=Iosevka Nerd Font 12
gtk-cursor-theme-name=default
gtk-cursor-theme-size=24
gtk-toolbar-style=GTK_TOOLBAR_ICONS
gtk-toolbar-icon-size=GTK_ICON_SIZE_LARGE_TOOLBAR
gtk-button-images=0
gtk-menu-images=0
gtk-sound-theme-name=freedesktop
gtk-enable-event-sounds=1
gtk-enable-input-feedback-sounds=0
gtk-error-bell=1
gtk-xft-antialias=1
gtk-xft-hinting=1
gtk-xft-hintstyle=hintslight
gtk-xft-rgba=rgb
gtk-application-prefer-dark-theme=1
EOF

  write_if_missing "$HOME/.config/gtk-4.0/settings.ini" <<'EOF'
[Settings]
gtk-theme-name=adw-gtk3-dark
gtk-icon-theme-name=Papirus-Dark
gtk-font-name=Iosevka Nerd Font 12
gtk-cursor-theme-name=default
gtk-cursor-theme-size=24
gtk-sound-theme-name=freedesktop
gtk-error-bell=1
gtk-application-prefer-dark-theme=1
EOF

  write_if_missing "$HOME/.config/xsettingsd/xsettingsd.conf" <<'EOF'
Net/ThemeName "adw-gtk3-dark"
Net/IconThemeName "Papirus-Dark"
Gtk/CursorThemeName "default"
Net/SoundThemeName "freedesktop"
Net/EnableEventSounds 1
Net/EnableInputFeedbackSounds 0
Xft/Antialias 1
Xft/Hinting 1
Xft/HintStyle "hintslight"
Xft/RGBA "rgb"
EOF

  run fc-cache -f
}

step_link() {
  if [ "$DRY_RUN" -eq 1 ]; then
    "$ROOT/configs/link.sh" --dry-run
    return 0
  fi
  "$ROOT/configs/link.sh"
}

step_app_fonts() {
  run_script_dry_aware "$ROOT/scripts/26-set-app-fonts.sh"
}

step_wallpaper() {
  run_script_dry_aware "$ROOT/scripts/25-set-noctalia-wallpaper.sh"
}

step_keyring() {
  local -a args=(--no-boot --no-wallet)
  if [ "$ASSUME_YES" -eq 1 ]; then
    args+=(--yes)
  fi
  if [ "$DRY_RUN" -eq 1 ]; then
    cmdline "$ROOT/scripts/30-setup-keyring.sh" "${args[@]}"
    return 0
  fi
  "$ROOT/scripts/30-setup-keyring.sh" "${args[@]}"
}

step_quiet_boot() {
  run_script_dry_aware "$ROOT/scripts/10-quiet-boot.sh"
}

step_hypr_quiet() {
  run_script_dry_aware "$ROOT/scripts/50-hyprland-quiet.sh"
}

step_no_flash() {
  run_script_dry_aware "$ROOT/scripts/20-hyprland-no-wallpaper-flash.sh"
}

step_greeter() {
  run_script_dry_aware "$ROOT/scripts/40-set-noctalia-greeter.sh" --system-setup
}

step_shell() {
  local fish_bin="/usr/bin/fish" current
  [ -x "$fish_bin" ] || die "fish is not installed at $fish_bin"
  current="$(getent passwd "$USER" | cut -d: -f7)"
  if [ "$current" = "$fish_bin" ]; then
    say "Login shell is already fish."
    return 0
  fi
  if ! grep -qx "$fish_bin" /etc/shells; then
    run_sudo sh -c "printf '%s\n' '$fish_bin' >> /etc/shells"
  fi
  run_sudo chsh -s "$fish_bin" "$USER"
  say "Login shell changed to fish (takes effect at next login)."
}

step_services() {
  if systemctl list-unit-files NetworkManager.service >/dev/null 2>&1; then
    run_sudo systemctl enable --now NetworkManager.service
  fi
  if [ -d /sys/class/bluetooth ] && systemctl list-unit-files bluetooth.service >/dev/null 2>&1; then
    run_sudo systemctl enable --now bluetooth.service
  else
    info "No Bluetooth hardware detected; not enabling bluetooth.service."
  fi
}

step_verify() {
  local failures=0 wp
  wp="$(find -L "$DOTFILES/wallpapers" -maxdepth 1 -type f -iname 'claude*' -print 2>/dev/null | sort | head -n 1 || true)"

  check_cmd() {
    if command -v "$1" >/dev/null 2>&1; then
      say "OK      command: $1"
    else
      warn "MISSING command: $1"
      failures=$((failures + 1))
    fi
  }
  check_pkg() {
    if pkg_installed "$1"; then
      say "OK      package: $1"
    else
      warn "MISSING package: $1"
      failures=$((failures + 1))
    fi
  }
  check_link() {
    if [ -L "$1" ] && [ -e "$1" ]; then
      say "OK      link: $1"
    else
      warn "MISSING link: $1"
      failures=$((failures + 1))
    fi
  }

  for c in hyprctl foot fish helix noctalia noctalia-greeter yay gsettings; do
    check_cmd "$c"
  done
  for p in hyprland uwsm noctalia noctalia-greeter greetd foot fish helix qt6ct-kde qt5ct-kde kvantum adw-gtk-theme nwg-look; do
    check_pkg "$p"
  done
  for l in "$HOME/.config/hypr" "$HOME/.config/foot" "$HOME/.config/fish" "$HOME/.config/helix" "$HOME/.config/noctalia"; do
    check_link "$l"
  done

  if [ -n "$wp" ] && [ -f "$wp" ]; then
    say "OK      wallpaper: $wp"
    if grep -qF "$wp" "$HOME/.config/noctalia/noctalia-config.toml" 2>/dev/null; then
      say "OK      Noctalia config points at the dotfiles wallpaper"
    else
      warn "Noctalia config does not point at $wp"
      failures=$((failures + 1))
    fi
  else
    warn "No Claude wallpaper found in $DOTFILES/wallpapers"
    failures=$((failures + 1))
  fi

  if command -v fish >/dev/null 2>&1; then
    if fish -n "$DOTFILES/configs/fish/config.fish" >/dev/null 2>&1; then
      say "OK      fish config syntax"
    else
      warn "fish config syntax check failed"
      failures=$((failures + 1))
    fi
  fi

  if command -v noctalia >/dev/null 2>&1; then
    if noctalia config validate "$HOME/.config/noctalia/noctalia-config.toml" >/dev/null 2>&1; then
      say "OK      Noctalia config validates"
    else
      warn "Noctalia config validation failed"
      failures=$((failures + 1))
    fi
  fi

  if systemctl is-enabled greetd.service >/dev/null 2>&1; then
    say "OK      greetd.service is enabled"
  else
    warn "greetd.service is not enabled"
    failures=$((failures + 1))
  fi

  local dm
  dm="$(readlink -f /etc/systemd/system/display-manager.service 2>/dev/null || true)"
  if [ "$dm" = "/usr/lib/systemd/system/greetd.service" ]; then
    say "OK      display-manager -> greetd"
  else
    warn "display-manager points to '${dm:-nothing}', expected greetd"
    failures=$((failures + 1))
  fi

  if [ "$failures" -eq 0 ]; then
    say "All verification checks passed."
  else
    warn "$failures verification check(s) need attention (see above)."
  fi
  return 0
}

# ---------------------------------------------------------------- registry
STEP_IDS=()
declare -A STEP_TITLE=()
declare -A STEP_DESC=()
declare -A STEP_FUNC=()

add_step() { # add_step <id> <title> <description> <function>
  STEP_IDS+=("$1")
  STEP_TITLE["$1"]="$2"
  STEP_DESC["$1"]="$3"
  STEP_FUNC["$1"]="$4"
}

add_step upgrade    "System upgrade"                "pacman -Syu, then install the base Wayland/Hyprland stack" step_upgrade
add_step packages   "Official packages"             "Wayland, Hyprland, Noctalia, apps, fonts, theming, keyring" step_packages
add_step yay        "Build yay from source"         "bootstrap the AUR helper with makepkg" step_yay
add_step aur        "AUR packages"                  "qt6ct-kde and qt5ct-kde" step_aur
add_step theme      "Fonts and GTK theme"           "Iosevka Nerd Font 12, adw-gtk3, Papirus, gsettings" step_theme
add_step link       "Link dotfiles"                 "fish, foot, hypr, noctalia, helix, starship, Noctalia state" step_link
add_step app_fonts  "Apply fonts everywhere"        "Iosevka Nerd Font 12 in GTK, Qt, xsettingsd, foot, kitty" step_app_fonts
add_step quiet_boot "Quiet boot"                    "hide kernel/systemd text on the console" step_quiet_boot
add_step no_flash   "No Hyprland wallpaper flash"   "disable wall0/1/2.png and the splash" step_no_flash
add_step wallpaper  "Noctalia wallpaper"            "point Noctalia at dotfiles/wallpapers/Claude-*.jpg" step_wallpaper
add_step keyring    "KWallet keyring"               "PAM unlock + Secret Service for clipboard/notification history" step_keyring
add_step greeter    "Noctalia greeter"              "install/enable greetd, disable other display managers" step_greeter
add_step hypr_quiet "Quiet Hyprland session"        "redirect start-hyprland output and set the greeter session" step_hypr_quiet
add_step shell      "fish login shell"              "chsh to /usr/bin/fish" step_shell
add_step services   "Enable services"               "NetworkManager and Bluetooth" step_services
add_step verify     "Verify"                        "check commands, links, wallpaper, greetd" step_verify

if [ "$LIST_ONLY" -eq 1 ]; then
  for id in "${STEP_IDS[@]}"; do
    printf '  %-12s %-32s %s\n' "$id" "${STEP_TITLE[$id]}" "${STEP_DESC[$id]}"
  done
  exit 0
fi

# ---------------------------------------------------------------- execution
mkdir -p "$STATE_DIR" "$BACKUP_DIR"
LOG_FILE="$STATE_DIR/install-$(date +%Y%m%d-%H%M%S).log"
exec > >(tee -a "$LOG_FILE") 2>&1

trap 'rc=$?; if [ "$rc" -ne 0 ]; then error "Installer stopped (exit $rc). Log: $LOG_FILE"; error "Re-run the same command to resume; completed steps are remembered."; fi' EXIT

section "Arch + Hyprland + Noctalia installer"
say "Dotfiles: $DOTFILES"
say "User:     $USER ($HOME)"
say "Log:      $LOG_FILE"
say "State:    $STATE_FILE"
if [ "$DRY_RUN" -eq 1 ]; then
  warn "DRY RUN: commands are printed but nothing is changed."
fi

if [ "$FRESH" -eq 1 ]; then
  state_clear
  say "Cleared saved progress (--fresh)."
fi

for id in "${STEP_IDS[@]}"; do
  if [ -n "${STEP_FUNC[$id]:-}" ]; then
    :
  else
    die "Step '$id' has no function."
  fi
done

if [ -n "$ONLY" ]; then
  IFS=',' read -r -a ONLY_IDS <<<"$ONLY"
  for id in "${ONLY_IDS[@]}"; do
    [ -n "${STEP_FUNC[$id]:-}" ] || die "Unknown step in --only: $id (use --list)"
  done
  say "Only these steps will run: ${ONLY_IDS[*]}"
fi

FROM_INDEX=0
if [ -n "$FROM_ID" ]; then
  found=0
  for i in "${!STEP_IDS[@]}"; do
    if [ "${STEP_IDS[$i]}" = "$FROM_ID" ]; then
      FROM_INDEX=$i
      found=1
      break
    fi
  done
  [ "$found" -eq 1 ] || die "Unknown step in --from: $FROM_ID (use --list)"
  say "Starting at step: $FROM_ID"
fi

say "Plan:"
for i in "${!STEP_IDS[@]}"; do
  id="${STEP_IDS[$i]}"
  printf '  %2d. %-12s %s\n' "$((i + 1))" "$id" "${STEP_TITLE[$id]}"
done

sudo_ready

rc=0
for i in "${!STEP_IDS[@]}"; do
  id="${STEP_IDS[$i]}"

  if [ "$i" -lt "$FROM_INDEX" ]; then
    continue
  fi

  selected=0
  if [ -n "$ONLY" ]; then
    for only_id in "${ONLY_IDS[@]}"; do
      if [ "$only_id" = "$id" ]; then
        selected=1
        break
      fi
    done
    if [ "$selected" -eq 0 ]; then
      continue
    fi
  fi

  section "Step $((i + 1))/${#STEP_IDS[@]}: ${STEP_TITLE[$id]}"
  dim "${STEP_DESC[$id]}"

  force=0
  if [ -n "$ONLY" ] || [ "$DRY_RUN" -eq 1 ]; then
    force=1
  fi

  step_rc=0
  run_step "$id" "${STEP_TITLE[$id]}" "${STEP_FUNC[$id]}" "$force" || step_rc=$?
  if [ "$step_rc" -ne 0 ]; then
    rc="$step_rc"
    break
  fi
done

if [ "$rc" -ne 0 ]; then
  exit "$rc"
fi

section "Finished"
if [ -f "$STATE_FILE" ]; then
  say "Recorded steps:"
  while IFS='=' read -r id status; do
    [ -n "$id" ] || continue
    printf '  %-12s %s\n' "$id" "$status"
  done <"$STATE_FILE"
fi

cat <<'EOF'

What happens next
─────────────────
1. Reboot. The Noctalia greeter appears instead of the old login screen.
2. Log in. greetd stops the greeter and starts Hyprland through the quiet
   wrapper; the greeter is not drawn over the desktop.
3. On logout (or reboot) greetd starts the Noctalia greeter again.
4. First login only: create the KWallet wallet
     KWalletManager -> Wallet -> New Wallet -> "kdewallet"
     Encryption: Blowfish (classic)
     Password:   your LOGIN password
   This is what keeps Noctalia clipboard and notification history across
   reboots. Then run:
     noctalia msg config-reload
5. Check monitors from inside Hyprland:
     hyprctl monitors
6. If the greeter should mirror your Noctalia wallpaper/colors:
     noctalia msg greeter-sync

EOF

if [ "$NO_REBOOT" -eq 1 ]; then
  say "Reboot skipped (--no-reboot)."
  exit 0
fi

if [ "$REBOOT_OK" -eq 1 ]; then
  say "Rebooting (--reboot)."
  run_sudo reboot
  exit 0
fi

if [ "$DRY_RUN" -eq 1 ]; then
  say "Dry run complete. Re-run without --dry-run to apply."
  exit 0
fi

if [ "$ASSUME_YES" -eq 1 ]; then
  say "Install finished. Reboot when ready (run with --reboot to do it automatically)."
  exit 0
fi

if ask_yes_no "Reboot now to start the Noctalia greeter?" n; then
  run_sudo reboot
else
  say "Reboot skipped. Run 'sudo reboot' when ready."
fi
