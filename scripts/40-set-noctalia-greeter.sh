#!/usr/bin/env bash
# 40-set-noctalia-greeter.sh
#
# Make noctalia-greeter the display greeter on this machine:
#
#   1. Checks that greetd and noctalia-greeter are installed.
#   2. Creates the "greeter" system user if it is missing.
#   3. Backs up and rewrites /etc/greetd/config.toml so greetd runs
#      /usr/bin/noctalia-greeter-session as that greeter user.
#   4. Disables any other display manager that is currently enabled
#      (sddm, gdm, lightdm, ly, lxdm, slim, xdm, cosmic-greeter).
#   5. Enables greetd.service, which then owns display-manager.service.
#
# The running session is never stopped or restarted: switching a display
# manager from inside a graphical session would kill that session. Reboot
# after the script finishes to actually land in noctalia-greeter.
#
# Run as your normal user:
#   ~/dotfiles/scripts/40-set-noctalia-greeter.sh
#   ~/dotfiles/scripts/40-set-noctalia-greeter.sh --dry-run
#   ~/dotfiles/scripts/40-set-noctalia-greeter.sh --system-setup
#
# Or as root:
#   sudo ~/dotfiles/scripts/40-set-noctalia-greeter.sh
#
# --system-setup additionally runs the helper shipped by noctalia-greeter
# (PAM runtime patch + synced appearance under /var/lib/noctalia-greeter).
# It is opt-in because it edits PAM and overwrites the synced appearance.
#
# Overrides:
#   GREETER_USER=greeter
#   GREETER_VT=1
#   NOCTALIA_GREETER_SESSION_BIN=/usr/bin/noctalia-greeter-session

set -euo pipefail

SESSION_BIN="${NOCTALIA_GREETER_SESSION_BIN:-/usr/bin/noctalia-greeter-session}"
GREETER_USER_OVERRIDE="${GREETER_USER:-}"
GREETER_VT_OVERRIDE="${GREETER_VT:-}"
GREETD_DIR="/etc/greetd"
GREETD_TOML="$GREETD_DIR/config.toml"
GREETER_STATE_DIR="/var/lib/noctalia-greeter"
NOCTALIA_SYSTEM_SETUP="/usr/share/noctalia-greeter/setup_greeter_system.sh"
DM_ALIAS="/etc/systemd/system/display-manager.service"
KNOWN_DMS=(sddm gdm lightdm ly lxdm slim xdm cosmic-greeter)
TS="$(date +%Y%m%d-%H%M%S)"

DRY_RUN=0
RUN_SYSTEM_SETUP=0
BACKUPS=()
DISABLED_DMS=()
CONFIG_CHANGED=0
PREV_DM=""
GREETER_USER=""
GREETER_VT=""

say()  { printf '\033[1;32m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[!]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[ERROR]\033[0m %s\n' "$*" >&2; exit 1; }

usage() {
  awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "$0"
  exit 0
}

for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY_RUN=1 ;;
    --system-setup) RUN_SYSTEM_SETUP=1 ;;
    --skip-system-setup) RUN_SYSTEM_SETUP=0 ;;
    -h|--help) usage ;;
    *) die "Unknown argument: $arg (try --help)" ;;
  esac
done

command -v systemctl >/dev/null 2>&1 || die "systemctl not found; this script targets systemd."

# Use sudo only when not already root.
if [ "$(id -u)" -eq 0 ]; then
  SUDO=""
else
  command -v sudo >/dev/null 2>&1 || die "sudo is required (or run this script as root)."
  SUDO="sudo"
fi

as_root() {
  if [ "$DRY_RUN" -eq 1 ]; then
    printf 'would run:'
    printf ' %q' "$@"
    printf '\n'
  else
    "$@"
  fi
}

root_test() {
  if [ "$(id -u)" -eq 0 ]; then
    test "$@"
  else
    $SUDO test "$@"
  fi
}

backup() {
  local f="$1"
  local b="$f.bak.$TS"
  if [ "$DRY_RUN" -eq 1 ]; then
    say "would back up $f (if present) -> $b"
    return 0
  fi
  root_test -e "$f" || return 0
  as_root $SUDO cp -a "$f" "$b"
  say "backed up $f -> $b"
  BACKUPS+=("$b")
}

unit_exists() {
  systemctl list-unit-files --type=service --no-legend "$1" 2>/dev/null | grep -q .
}

current_dm_unit() {
  local target
  target="$(readlink -f "$DM_ALIAS" 2>/dev/null || true)"
  [ -n "$target" ] || return 0
  basename "$target"
}

# Read a simple key from a section of the existing greetd config. Values are
# plain strings/numbers in practice; this is deliberately not a TOML parser.
read_greetd_key() {
  local section="$1" key="$2"
  {
    if [ -r "$GREETD_TOML" ]; then
      cat "$GREETD_TOML"
    elif [ "$DRY_RUN" -eq 1 ]; then
      cat "$GREETD_TOML" 2>/dev/null || true
    else
      $SUDO cat "$GREETD_TOML" 2>/dev/null || true
    fi
  } | awk -v section="$section" -v key="$key" '
    /^[[:space:]]*\[/ {
      s = $0
      sub(/^[[:space:]]*\[/, "", s)
      sub(/\].*$/, "", s)
      gsub(/[[:space:]]/, "", s)
      cur = s
      next
    }
    cur == section && $0 ~ ("^[[:space:]]*" key "[[:space:]]*=") {
      v = $0
      sub(/^[^=]*=[[:space:]]*/, "", v)
      sub(/[[:space:]]*#.*$/, "", v)
      gsub(/"/, "", v)
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", v)
      print v
      exit
    }
  '
}

render_config() {
  cat <<EOF
[terminal]
vt = $GREETER_VT

[default_session]
command = "$SESSION_BIN"
user = "$GREETER_USER"
EOF
}

TMP_CONFIG="$(mktemp)"
cleanup() { rm -f "$TMP_CONFIG"; }
trap cleanup EXIT

# ---------------------------------------------------------------- checks
[ -x "$SESSION_BIN" ] || die "$SESSION_BIN not found.
Install the greeter first:
  sudo pacman -S --needed greetd noctalia-greeter"

command -v greetd >/dev/null 2>&1 \
  || die "greetd is not installed. Install it with:
  sudo pacman -S --needed greetd noctalia-greeter"

unit_exists greetd.service \
  || die "greetd.service not found. Install greetd first."

GREETER_USER="${GREETER_USER_OVERRIDE:-$(read_greetd_key default_session user)}"
GREETER_USER="${GREETER_USER:-greeter}"
GREETER_VT="${GREETER_VT_OVERRIDE:-$(read_greetd_key terminal vt)}"
GREETER_VT="${GREETER_VT:-1}"

[[ "$GREETER_USER" =~ ^[a-z_][a-z0-9_-]*$ ]] \
  || die "Invalid greeter username: $GREETER_USER"
[[ "$GREETER_VT" =~ ^[0-9]+$ ]] \
  || die "Invalid VT number: $GREETER_VT (expected a number such as 1)"

# Prompt for the sudo password once, unless we are already root or dry-running.
if [ "$DRY_RUN" -eq 0 ] && [ "$(id -u)" -ne 0 ]; then
  $SUDO -v || die "sudo authentication failed."
fi

PREV_DM="$(current_dm_unit)"
say "Current display manager: ${PREV_DM:-none (no display-manager.service)}"
say "Target greeter: $SESSION_BIN (user: $GREETER_USER, VT: $GREETER_VT)"

# ---------------------------------------------------------------- greeter user
if id -u "$GREETER_USER" >/dev/null 2>&1; then
  say "Greeter user '$GREETER_USER' already exists."
else
  say "Creating system user '$GREETER_USER'"
  if getent group video >/dev/null 2>&1; then
    as_root $SUDO useradd -r -s /usr/bin/nologin -d "$GREETER_STATE_DIR" \
      -G video "$GREETER_USER"
  else
    as_root $SUDO useradd -r -s /usr/bin/nologin -d "$GREETER_STATE_DIR" \
      "$GREETER_USER"
  fi
fi

# The greeter stores its synced appearance here. Package setup creates it too;
# do it here so the greeter also works without --system-setup.
say "Ensuring $GREETER_STATE_DIR"
if [ "$DRY_RUN" -eq 1 ]; then
  say "would create $GREETER_STATE_DIR owned by $GREETER_USER (mode 0750)"
else
  $SUDO install -d -m 0750 "$GREETER_STATE_DIR"
  $SUDO chown "$GREETER_USER" "$GREETER_STATE_DIR"
fi

# ---------------------------------------------------------------- greetd config
render_config >"$TMP_CONFIG"

if [ "$DRY_RUN" -eq 1 ]; then
  say "would write $GREETD_TOML:"
  sed 's/^/    /' "$TMP_CONFIG"
  CONFIG_CHANGED=1
elif root_test -e "$GREETD_TOML" && $SUDO cmp -s "$TMP_CONFIG" "$GREETD_TOML"; then
  say "$GREETD_TOML is already correct."
else
  backup "$GREETD_TOML"
  say "Writing $GREETD_TOML"
  as_root $SUDO install -d -m 0755 "$GREETD_DIR"
  as_root $SUDO install -m 0644 "$TMP_CONFIG" "$GREETD_TOML"
  CONFIG_CHANGED=1
fi

# ---------------------------------------------------------------- disable old DMs
for dm in "${KNOWN_DMS[@]}"; do
  unit="$dm.service"
  unit_exists "$unit" || continue

  state="$(systemctl is-enabled "$unit" 2>/dev/null || true)"
  [ -n "$state" ] || state="unknown"

  if [ "$state" = "enabled" ] || [ "$state" = "enabled-runtime" ] \
    || { [ "$unit" = "$PREV_DM" ] && [ "$state" != "masked" ]; }; then
    say "Disabling $unit (was: $state)"
    as_root $SUDO systemctl disable "$unit" >/dev/null
    DISABLED_DMS+=("$unit")
  elif [ "$state" != "disabled" ] && [ "$state" != "masked" ] \
    && [ "$state" != "static" ]; then
    warn "$unit is '$state'; leaving it untouched."
  fi
done

# ---------------------------------------------------------------- enable greetd
if [ "$(systemctl is-enabled greetd.service 2>/dev/null || true)" = "masked" ]; then
  say "Unmasking greetd.service"
  as_root $SUDO systemctl unmask greetd.service >/dev/null
fi

say "Enabling greetd.service"
as_root $SUDO systemctl enable greetd.service >/dev/null

# ---------------------------------------------------------------- optional setup
if [ "$RUN_SYSTEM_SETUP" -eq 1 ]; then
  if [ -x "$NOCTALIA_SYSTEM_SETUP" ]; then
    say "Running noctalia-greeter system setup (PAM + appearance)"
    as_root $SUDO "$NOCTALIA_SYSTEM_SETUP"
  else
    warn "$NOCTALIA_SYSTEM_SETUP not found; skipping --system-setup."
  fi
fi

# ---------------------------------------------------------------- verify
if [ "$DRY_RUN" -eq 0 ]; then
  grep -Fqx "command = \"$SESSION_BIN\"" "$GREETD_TOML" \
    || die "$GREETD_TOML does not contain the expected command."
  grep -Fqx "user = \"$GREETER_USER\"" "$GREETD_TOML" \
    || die "$GREETD_TOML does not contain the expected user."

  [ "$(systemctl is-enabled greetd.service 2>/dev/null || true)" = "enabled" ] \
    || die "greetd.service is not enabled."

  now_dm="$(current_dm_unit)"
  if [ "$now_dm" != "greetd.service" ]; then
    warn "display-manager.service still points to '${now_dm:-nothing}'."
    warn "Check: systemctl get-default; ls -l $DM_ALIAS"
  else
    say "display-manager.service -> greetd.service"
  fi
fi

# ---------------------------------------------------------------- summary
cat <<EOF

Greeter:
  command : $SESSION_BIN
  user    : $GREETER_USER
  VT      : $GREETER_VT
  config  : $GREETD_TOML

Display manager:
  enabled : greetd.service
EOF

if [ "${#DISABLED_DMS[@]}" -gt 0 ]; then
  printf '  disabled:'
  printf ' %s' "${DISABLED_DMS[@]}"
  printf '\n'
else
  printf '  disabled: (none)\n'
fi

cat <<EOF

Next:
  Reboot to actually switch to noctalia-greeter.

  This script never stops or restarts the display manager, because doing that
  from inside a graphical session would terminate the session.
EOF

if [ -n "$PREV_DM" ] && [ "$PREV_DM" != "greetd.service" ]; then
  cat <<EOF

  You are currently running under $PREV_DM. It keeps running until reboot;
  after the reboot greetd will start noctalia-greeter instead.
EOF
elif [ "$CONFIG_CHANGED" -eq 1 ] && systemctl is-active --quiet greetd.service 2>/dev/null; then
  cat <<EOF

  greetd is active with the previous configuration. Reboot to reload it, or
  from a TTY (not from this graphical session) run:

    sudo systemctl restart greetd
EOF
fi

if [ "${#BACKUPS[@]}" -gt 0 ]; then
  printf '\nBackups:\n'
  printf '  %s\n' "${BACKUPS[@]}"
fi

cat <<EOF

Rollback:
  ${SUDO:+sudo }cp -a "$GREETD_TOML.bak.$TS" "$GREETD_TOML" 2>/dev/null || true
  ${SUDO:+sudo }systemctl disable greetd.service
EOF

if [ -n "$PREV_DM" ] && [ "$PREV_DM" != "greetd.service" ]; then
  printf '  %ssystemctl enable %s\n' "${SUDO:+sudo }" "$PREV_DM"
fi

if [ "$DRY_RUN" -eq 1 ]; then
  cat <<EOF

Dry run only: nothing was written. Re-run without --dry-run to apply.
EOF
fi
