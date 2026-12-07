#!/usr/bin/env bash
# 30-setup-keyring.sh
#
# One-shot setup for Noctalia v5 clipboard + notification history persistence
# on Arch Linux, plus quiet boot (systemd-boot, UKI or loader entries).
#
# What it does:
#   1. Installs kwallet, kwallet-pam, kwalletmanager, libsecret, python.
#   2. Removes gnome-keyring so KWallet is the only Secret Service provider.
#   3. Makes sure a wallet named `kdewallet` exists:
#        - renames an existing `Default keyring` wallet (or another chosen one), or
#        - launches KWalletManager so you can create `kdewallet` with your login password.
#   4. Sets ~/.config/kwalletrc:
#        [Wallet] Default Wallet=kdewallet
#        [org.freedesktop.secrets] apiEnabled=true
#   5. Adds ~/.local/share/dbus-1/services/org.freedesktop.secrets.service -> ksecretd.
#   6. Adds pam_kwallet5 force_run + kwalletd=/usr/bin/ksecretd to the display-manager PAM file.
#   7. Adds /usr/lib/pam_kwallet_init to Hyprland autostart.
#   8. Appends quiet kernel options to /etc/kernel/cmdline + rebuilds the UKI,
#      or to /boot/loader/entries/*.conf if you use loader entries.
#
# Run as your NORMAL user (not root):
#   bash 30-setup-keyring.sh
#   bash 30-setup-keyring.sh --yes        # accept package removal/renames
#   bash 30-setup-keyring.sh --no-boot    # skip kernel cmdline changes
#   bash 30-setup-keyring.sh --no-wallet  # configure everything, create wallet later
#
# --no-wallet is used by ../install.sh: on a fresh machine there is no graphical
# session yet, so the wallet is created after the first Hyprland login.
#
# Every file is backed up as <file>.bak.<timestamp> before editing.

set -euo pipefail

ASSUME_YES=0
SKIP_BOOT="${SKIP_BOOT:-0}"
SKIP_WALLET="${SKIP_WALLET:-0}"

usage() {
  sed -n '2,31p' "$0" | sed 's/^# \{0,1\}//'
  exit 0
}

for arg in "$@"; do
  case "$arg" in
    -y|--yes) ASSUME_YES=1 ;;
    --no-boot) SKIP_BOOT=1 ;;
    --no-wallet) SKIP_WALLET=1 ;;
    -h|--help) usage ;;
    *) echo "Unknown argument: $arg" >&2; exit 1 ;;
  esac
done

say()  { printf '\033[1;32m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[!]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[ERROR]\033[0m %s\n' "$*" >&2; exit 1; }

ask_yes() {
  [ "$ASSUME_YES" -eq 1 ] && return 0
  local a
  read -r -p "$1 [Y/n] " a
  case "${a:-Y}" in y|Y|yes|YES) return 0 ;; *) return 1 ;; esac
}

# ---------------------------------------------------------------- environment
if [ "$(id -u)" -eq 0 ]; then
  if [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != "root" ] && command -v sudo >/dev/null 2>&1; then
    exec sudo -u "$SUDO_USER" -- bash "$0" "$@"
  fi
  die "Run this as your normal user, not root."
fi

TARGET_USER="$(id -un)"
TARGET_HOME="$HOME"
XDG_CONFIG_DIR="${XDG_CONFIG_HOME:-$TARGET_HOME/.config}"
XDG_DATA_DIR="${XDG_DATA_HOME:-$TARGET_HOME/.local/share}"
XDG_STATE_DIR="${XDG_STATE_HOME:-$TARGET_HOME/.local/state}"
TS="$(date +%Y%m%d-%H%M%S)"
LOG="$TARGET_HOME/setup-keyring-$TS.log"
exec > >(tee -a "$LOG") 2>&1

command -v pacman >/dev/null || die "This script targets Arch Linux (pacman)."
command -v sudo   >/dev/null || die "sudo is required."

say "Log: $LOG"
say "Target user: $TARGET_USER ($TARGET_HOME)"

backup() {
  local f="$1"
  [ -e "$f" ] || return 0
  cp -a "$f" "$f.bak.$TS"
  say "Backed up: $f -> $f.bak.$TS"
}

# ---------------------------------------------------------------- packages
say "Installing KWallet packages"
sudo pacman -S --needed --noconfirm kwallet kwallet-pam kwalletmanager libsecret python

if pacman -Q gnome-keyring >/dev/null 2>&1; then
  REQ="$(pacman -Qi gnome-keyring | awk -F': ' '/^Required By/{print $2}' | xargs)"
  if [ "$REQ" != "None" ] && [ -n "$REQ" ]; then
    warn "gnome-keyring is required by: $REQ -- NOT removing it."
    warn "KWallet may not become the Secret Service provider while gnome-keyring is installed."
  elif ask_yes "Remove gnome-keyring so KWallet is the only Secret Service provider?"; then
    sudo pacman -R --noconfirm gnome-keyring
  else
    warn "gnome-keyring left installed; KWallet may not become the provider."
  fi
else
  say "gnome-keyring is not installed (good)."
fi

[ -e /usr/lib/security/pam_kwallet5.so ] || die "pam_kwallet5.so is missing (kwallet-pam failed to install)."

if pgrep -x gnome-keyring-daemon >/dev/null 2>&1; then
  warn "gnome-keyring-daemon is still running in this session; reboot or log out so KWallet takes over."
fi

# ---------------------------------------------------------------- kwalletrc
KWR="$XDG_CONFIG_DIR/kwalletrc"
mkdir -p "$XDG_CONFIG_DIR"
backup "$KWR"
python3 - "$KWR" <<'PY'
import configparser, os, sys
p = sys.argv[1]
c = configparser.ConfigParser(strict=False)
c.optionxform = str
if os.path.exists(p):
    c.read(p)
for sec, key, val in (
    ("Wallet", "Default Wallet", "kdewallet"),
    ("org.freedesktop.secrets", "apiEnabled", "true"),
):
    if not c.has_section(sec):
        c.add_section(sec)
    c.set(sec, key, val)
with open(p, "w") as f:
    c.write(f, space_around_delimiters=False)
PY
echo "--- kwalletrc ---"
cat "$KWR"

# ---------------------------------------------------------------- wallet
KW="$XDG_DATA_DIR/kwalletd"
mkdir -p "$KW"

stop_wallet_daemons() {
  pkill -u "$TARGET_USER" -x ksecretd   2>/dev/null || true
  pkill -u "$TARGET_USER" -x kwalletd6  2>/dev/null || true
  sleep 1
}

rename_wallet() {
  local old="$1" bk="$KW/backup-$TS"
  [ -f "$KW/$old.kwl" ] || { warn "Wallet '$old' not found."; return 1; }
  mkdir -p "$bk"
  cp -a "$KW/$old.kwl" "$bk/" 2>/dev/null || true
  cp -a "$KW/$old.salt" "$bk/" 2>/dev/null || true
  cp -a "$KW/${old}_attributes.json" "$bk/" 2>/dev/null || true
  [ -e "$KW/kdewallet.salt" ] && cp -a "$KW/kdewallet.salt" "$bk/kdewallet.salt.stray" 2>/dev/null || true
  stop_wallet_daemons
  mv "$KW/$old.kwl" "$KW/kdewallet.kwl"
  [ -e "$KW/$old.salt" ] && mv -f "$KW/$old.salt" "$KW/kdewallet.salt" || true
  [ -e "$KW/${old}_attributes.json" ] && mv -f "$KW/${old}_attributes.json" "$KW/kdewallet_attributes.json" || true
  say "Renamed wallet '$old' -> 'kdewallet' (backup: $bk)"
}

run_kwalletmanager() {
  local bin
  bin="$(command -v kwalletmanager5 || command -v kwalletmanager6 || command -v kwalletmanager || true)"
  [ -n "$bin" ] || return 1
  setsid "$bin" >/dev/null 2>&1 &
  return 0
}

create_wallet_gui() {
  [ -f "$KW/kdewallet.kwl" ] && return 0
  if [ -z "${WAYLAND_DISPLAY:-}${DISPLAY:-}" ] || [ ! -t 0 ]; then
    die "No graphical session/terminal to create a wallet. Log into Hyprland, open KWalletManager, create wallet 'kdewallet' with your LOGIN password (Blowfish), then re-run this script."
  fi
  say "Launching KWalletManager"
  run_kwalletmanager || die "kwalletmanager5 not found. Install 'kwalletmanager' and re-run."
  cat <<'EOF'

  In KWalletManager:
    1. Wallet -> New Wallet  (or File -> New Wallet)
    2. Name:  kdewallet
    3. Encryption: Blowfish (classic) -- NOT GPG
    4. Password: the SAME password you type at the login screen
    5. Save, then return here.

EOF
  while [ ! -f "$KW/kdewallet.kwl" ]; do
    read -r -p "Press Enter after creating 'kdewallet' (type 'skip' to abort): " ans
    [ "$ans" = "skip" ] && die "Aborted: kdewallet was not created."
  done
  say "kdewallet created."
}

if [ "$SKIP_WALLET" -eq 1 ]; then
  warn "Skipping KWallet wallet creation (--no-wallet)."
  warn "After your first graphical login, run KWalletManager and create wallet"
  warn "'kdewallet' (Blowfish) with your LOGIN password, then reboot."
else
  say "Checking KWallet wallets"
  if [ -f "$KW/kdewallet.kwl" ]; then
    say "kdewallet already exists."
  elif [ -f "$KW/Default keyring.kwl" ]; then
    say "Found wallet 'Default keyring' but no 'kdewallet'."
    if ask_yes "Rename 'Default keyring' to 'kdewallet' (preserves its secrets)?"; then
      rename_wallet "Default keyring"
    else
      warn "PAM will NOT unlock 'Default keyring'."
      create_wallet_gui
    fi
  else
    mapfile -t OTHERS < <(find "$KW" -maxdepth 1 -name '*.kwl' -printf '%f\n' 2>/dev/null | sed 's/\.kwl$//' | grep -vx 'kdewallet' || true)
    if [ "${#OTHERS[@]}" -gt 0 ]; then
      say "Existing wallets: ${OTHERS[*]}"
      if [ -t 0 ] && [ "$ASSUME_YES" -eq 0 ]; then
        read -r -p "Type the wallet name to rename to 'kdewallet' (empty = create new): " PICK
        if [ -n "$PICK" ] && [ -f "$KW/$PICK.kwl" ]; then
          rename_wallet "$PICK"
        else
          create_wallet_gui
        fi
      else
        create_wallet_gui
      fi
    else
      say "No wallet found."
      create_wallet_gui
    fi
  fi

  [ -f "$KW/kdewallet.kwl" ] || die "kdewallet.kwl still missing."

  OTHER_WALLETS="$(find "$KW" -maxdepth 1 -name '*.kwl' -printf '%f\n' 2>/dev/null | sed 's/\.kwl$//' | grep -vx 'kdewallet' || true)"
  if [ -n "$OTHER_WALLETS" ]; then
    warn "Other wallets still exist: $(echo "$OTHER_WALLETS" | tr '\n' ' ')"
    warn "If PAM fails to unlock kdewallet, keep only kdewallet (KWallet 'Use One Wallet' issue)."
  fi
fi

# ---------------------------------------------------------------- dbus service
DBUS_DIR="$XDG_DATA_DIR/dbus-1/services"
DBUS_FILE="$DBUS_DIR/org.freedesktop.secrets.service"
mkdir -p "$DBUS_DIR"
backup "$DBUS_FILE"
cat > "$DBUS_FILE" <<'EOF'
[D-BUS Service]
Name=org.freedesktop.secrets
Exec=/usr/bin/ksecretd
EOF
say "Wrote $DBUS_FILE"

# ---------------------------------------------------------------- PAM
PAM_FILE=""
for f in /etc/pam.d/greetd /etc/pam.d/sddm /etc/pam.d/lightdm /etc/pam.d/login; do
  if [ -f "$f" ]; then PAM_FILE="$f"; break; fi
done
[ -n "$PAM_FILE" ] || die "No supported PAM file found (greetd/sddm/lightdm/login)."

say "Updating $PAM_FILE"
sudo cp -a "$PAM_FILE" "$PAM_FILE.bak.$TS"
sudo python3 - "$PAM_FILE" <<'PY'
import re, sys
p = sys.argv[1]
lines = open(p).read().splitlines(True)
auth = 'auth       optional     pam_kwallet5.so\n'
sess = 'session    optional     pam_kwallet5.so auto_start force_run kwalletd=/usr/bin/ksecretd\n'
out, have_auth, have_sess = [], False, False
for ln in lines:
    if re.match(r'^\s*-?auth\s+.*pam_kwallet5\.so', ln):
        out.append(auth); have_auth = True
    elif re.match(r'^\s*-?session\s+.*pam_kwallet5\.so', ln):
        out.append(sess); have_sess = True
    else:
        out.append(ln)
if not have_auth:
    out.append(auth)
if not have_sess:
    out.append(sess)
open(p, 'w').writelines(out)
PY
echo "--- PAM diff ---"
sudo diff -u "$PAM_FILE.bak.$TS" "$PAM_FILE" || true

# ---------------------------------------------------------------- Hyprland autostart
HL_LUA="$XDG_CONFIG_DIR/hypr/autostart.lua"
HL_CONF="$XDG_CONFIG_DIR/hypr/hyprland.conf"

if [ -f "$HL_LUA" ]; then
  backup "$HL_LUA"
  python3 - "$HL_LUA" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
if "/usr/lib/pam_kwallet_init" not in s:
    marker = 'hl.exec_cmd("dbus-update-activation-environment --systemd --all")'
    line = '  hl.exec_cmd("/usr/lib/pam_kwallet_init")'
    if marker in s:
        s = s.replace(marker, marker + "\n" + line, 1)
    else:
        s += '\nhl.on("hyprland.start", function()\n  hl.exec_cmd("/usr/lib/pam_kwallet_init")\nend)\n'
    open(p, "w").write(s)
PY
  echo "--- $HL_LUA diff ---"
  diff -u "$HL_LUA.bak.$TS" "$HL_LUA" || true
elif [ -f "$HL_CONF" ]; then
  if ! grep -q 'pam_kwallet_init' "$HL_CONF"; then
    backup "$HL_CONF"
    printf '\n# KWallet PAM socket (Noctalia secret storage)\nexec-once = /usr/lib/pam_kwallet_init\n' >> "$HL_CONF"
    echo "--- $HL_CONF diff ---"
    diff -u "$HL_CONF.bak.$TS" "$HL_CONF" || true
  fi
else
  warn "No Hyprland autostart found; add '/usr/lib/pam_kwallet_init' to your compositor autostart manually."
fi

# ---------------------------------------------------------------- boot options
apply_boot_options() {
  local tokens="quiet loglevel=3 systemd.show_status=auto rd.udev.log_level=3"
  local applied=0

  # UKI path
  if [ -f /etc/kernel/cmdline ] && compgen -G "/boot/EFI/Linux/*.efi" >/dev/null; then
    say "UKI detected: updating /etc/kernel/cmdline and rebuilding"
    sudo cp -a /etc/kernel/cmdline "/etc/kernel/cmdline.bak.$TS"
    sudo python3 - /etc/kernel/cmdline "$tokens" <<'PY'
import sys
p, toks = sys.argv[1], sys.argv[2].split()
s = open(p).read().rstrip("\n")
have = s.split()
for t in toks:
    if t not in have:
        s += " " + t
open(p, "w").write(s + "\n")
PY
    echo "--- /etc/kernel/cmdline diff ---"
    sudo diff -u "/etc/kernel/cmdline.bak.$TS" /etc/kernel/cmdline || true

    sudo mkdir -p "/var/backups/noctalia-setup-$TS"
    sudo cp -a /boot/EFI/Linux/*.efi "/var/backups/noctalia-setup-$TS/" 2>/dev/null || true
    if command -v mkinitcpio >/dev/null; then
      sudo mkinitcpio -P
    else
      warn "mkinitcpio not found; rebuild your UKI manually."
    fi
    applied=1

  # systemd-boot loader entries
  else
    local d f
    for d in /boot/loader/entries /efi/loader/entries; do
      [ -d "$d" ] || continue
      for f in "$d"/*.conf; do
        [ -e "$f" ] || continue
        sudo cp -a "$f" "$f.bak.$TS"
        sudo python3 - "$f" "$tokens" <<'PY'
import sys
p, toks = sys.argv[1], sys.argv[2].split()
lines = open(p).read().splitlines(True)
out, found = [], False
for ln in lines:
    if ln.lstrip().startswith("options"):
        found = True
        cur = ln.rstrip("\n"); have = cur.split()
        for t in toks:
            if t not in have:
                cur += " " + t
        out.append(cur + "\n")
    else:
        out.append(ln)
if not found:
    out.append("options " + " ".join(toks) + "\n")
open(p, "w").writelines(out)
PY
        echo "--- $f diff ---"
        sudo diff -u "$f.bak.$TS" "$f" || true
        applied=1
      done
    done
  fi

  if [ "$applied" -eq 0 ]; then
    warn "No UKI or systemd-boot loader entries found; kernel options not changed."
  fi
}

if [ "$SKIP_BOOT" -eq 1 ]; then
  warn "Skipping kernel cmdline changes (--no-boot / SKIP_BOOT=1)."
else
  apply_boot_options
fi

# ---------------------------------------------------------------- summary
cat <<EOF

============================================================================
Done.

Next:
  1. Reboot (or at least log out and back in).
  2. Verify the provider is KWallet:
       busctl --user list | grep org.freedesktop.secrets
  3. Verify the wallet is unlocked:
       busctl --user call org.freedesktop.secrets \\
         /org/freedesktop/secrets/collection/kdewallet \\
         org.freedesktop.DBus.Properties Get ss \\
         org.freedesktop.Secret.Collection Locked
     Expected: v b false
  4. Verify PAM did not skip:
       journalctl -b | grep pam_kwallet5
  5. Test history:  notify-send -a TestApp "test" "history check"
     Check $XDG_STATE_DIR/noctalia/notification_history.enc grows,
     then reboot and confirm the entry survives.

Important:
  - The kdewallet password MUST be your login password, or PAM cannot unlock it.
    If it is not, open KWalletManager -> Change Password and set it.
  - The backup of your old wallet (if it was renamed) is in $KW/backup-$TS/
  - Full log: $LOG
EOF

if [ "$SKIP_WALLET" -eq 1 ]; then
  cat <<EOF

Wallet creation was skipped (--no-wallet).
After the first graphical login:
  KWalletManager -> Wallet -> New Wallet -> name "kdewallet"
  Encryption: Blowfish (classic)
  Password:   your LOGIN password
Then run: noctalia msg config-reload
EOF
fi

cat <<EOF
============================================================================
EOF
