#!/usr/bin/env bash
# setup-hyprland-quiet.sh
#
# Fresh-system setup for a quiet Hyprland session on Arch + greetd +
# noctalia-greeter. It:
#
#   1. Installs /usr/local/bin/start-hyprland-quiet, which redirects
#      start-hyprland's stdout/stderr to ~/.cache/start-hyprland.log.
#      The log is truncated at each quiet-session login, so it does not grow
#      across sessions.
#   2. Installs /usr/share/wayland-sessions/hyprland-quiet.desktop.
#   3. Sets [session] default = "Hyprland (quiet)" in the declarative
#      /var/lib/noctalia-greeter/greeter.toml, which takes precedence over the
#      remembered last-used session.
#
# It does NOT edit /usr/share/wayland-sessions/hyprland.desktop, PAM config,
# the bootloader, or partitions. Every file it replaces is backed up as
# <file>.bak.<timestamp>.
#
# Run as your normal user:
#   ~/dotfiles/scripts/setup-hyprland-quiet.sh
#   ~/dotfiles/scripts/setup-hyprland-quiet.sh --dry-run
#
# Or as root:
#   sudo ~/dotfiles/scripts/setup-hyprland-quiet.sh
#
# After it succeeds: log out and back in. No reboot is needed.

set -euo pipefail

SESSION_NAME="Hyprland (quiet)"
DESKTOP_ID="hyprland-quiet.desktop"
WRAPPER="/usr/local/bin/start-hyprland-quiet"
SESSION_FILE="/usr/share/wayland-sessions/$DESKTOP_ID"
GREETER_DIR="/var/lib/noctalia-greeter"
GREETER_TOML="$GREETER_DIR/greeter.toml"
GREETD_TOML="/etc/greetd/config.toml"
TS="$(date +%Y%m%d-%H%M%S)"
DRY_RUN=0
BACKUPS=()
GREETER_BACKUP=""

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
    -h|--help) usage ;;
    *) die "Unknown argument: $arg" ;;
  esac
done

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

# Some targets (notably /var/lib/noctalia-greeter) are not readable by the
# normal user, so existence checks must go through sudo too.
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
    say "would back up $f if present -> $b"
    return 0
  fi
  root_test -e "$f" || return 0
  as_root $SUDO cp -a "$f" "$b"
  say "backed up $f -> $b"
  BACKUPS+=("$b")
  if [ "$f" = "$GREETER_TOML" ]; then
    GREETER_BACKUP="$b"
  fi
}

TMP_WRAPPER="$(mktemp)"
TMP_DESKTOP="$(mktemp)"
TMP_PY="$(mktemp)"
cleanup() { rm -f "$TMP_WRAPPER" "$TMP_DESKTOP" "$TMP_PY"; }
trap cleanup EXIT

# ---------------------------------------------------------------- checks
[ -x /usr/bin/start-hyprland ] || die "/usr/bin/start-hyprland not found. Install Hyprland first."
[ -d /usr/share/wayland-sessions ] || die "/usr/share/wayland-sessions does not exist."
command -v python3 >/dev/null 2>&1 || die "python3 is required to update greeter.toml."

HAVE_NOCTALIA=0
if [ -x /usr/bin/noctalia-greeter ] && [ -x /usr/bin/noctalia-greeter-session ]; then
  HAVE_NOCTALIA=1
else
  warn "noctalia-greeter not found; the session entry will still be installed, but"
  warn "the greeter default will be skipped. Pick 'Hyprland (quiet)' manually."
fi

if [ -f "$GREETD_TOML" ] && grep -qE '^[[:space:]]*command[[:space:]]*=.*--session[[:space:]]+hyprland-quiet\.desktop' "$GREETD_TOML"; then
  warn "Found an obsolete '--session hyprland-quiet.desktop' in $GREETD_TOML."
  warn "That is a .desktop filename, but noctalia expects the Name= value."
  warn "Remove that option so the command is just \"/usr/bin/noctalia-greeter-session\"."
fi

# ---------------------------------------------------------------- wrapper
cat >"$TMP_WRAPPER" <<'EOF'
#!/bin/sh
# Run Hyprland's launcher with its console output redirected to a per-user log.
# The log is truncated at each quiet-session login; Hyprland's own log remains
# in $XDG_RUNTIME_DIR/hypr/.
mkdir -p "$HOME/.cache"
exec /usr/bin/start-hyprland >"$HOME/.cache/start-hyprland.log" 2>&1
EOF
chmod 755 "$TMP_WRAPPER"

say "Installing $WRAPPER"
backup "$WRAPPER"
as_root $SUDO install -Dm755 "$TMP_WRAPPER" "$WRAPPER"

# ---------------------------------------------------------------- session entry
cat >"$TMP_DESKTOP" <<EOF
[Desktop Entry]
Name=$SESSION_NAME
Comment=Hyprland without console output
Exec=$WRAPPER
Type=Application
DesktopNames=Hyprland
EOF

say "Installing $SESSION_FILE"
backup "$SESSION_FILE"
as_root $SUDO install -Dm644 "$TMP_DESKTOP" "$SESSION_FILE"

# ---------------------------------------------------------------- greeter default
if [ "$HAVE_NOCTALIA" -eq 1 ]; then
  if [ "$DRY_RUN" -eq 1 ]; then
    say "would ensure $GREETER_DIR exists"
  elif ! root_test -d "$GREETER_DIR"; then
    as_root $SUDO install -d -o greeter -g greeter -m 750 "$GREETER_DIR"
  fi

  cat >"$TMP_PY" <<'PY'
import os
import pwd
import re
import sys
import tempfile

path = sys.argv[1]
value = sys.argv[2]

try:
    with open(path, "r", encoding="utf-8") as f:
        lines = f.readlines()
    st = os.stat(path)
except FileNotFoundError:
    lines = []
    st = None

section_re = re.compile(r"^\s*\[([^\]]+)\]\s*(?:#.*)?$")
default_re = re.compile(r"^\s*default\s*=")

out = []
in_session = False
session_found = False
default_written = False

def emit_default():
    global default_written
    out.append('default = "%s"\n' % value)
    default_written = True

for line in lines:
    m = section_re.match(line)
    if m:
        if in_session and not default_written:
            emit_default()
        in_session = (m.group(1).strip() == "session")
        if in_session:
            session_found = True
        out.append(line)
        continue

    if in_session and default_re.match(line):
        emit_default()
    else:
        out.append(line)

if in_session and not default_written:
    emit_default()

if not session_found:
    if out and not out[-1].endswith("\n"):
        out[-1] += "\n"
    out.append("\n[session]\n")
    emit_default()

fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path), prefix=".greeter.toml.")
try:
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        f.writelines(out)

    if st is not None:
        os.chmod(tmp, st.st_mode & 0o777)
        os.chown(tmp, st.st_uid, st.st_gid)
    else:
        os.chmod(tmp, 0o644)
        try:
            pw = pwd.getpwnam("greeter")
            os.chown(tmp, pw.pw_uid, pw.pw_gid)
        except KeyError:
            pass

    os.replace(tmp, path)
except BaseException:
    try:
        os.unlink(tmp)
    except FileNotFoundError:
        pass
    raise
PY

  say "Setting [session] default in $GREETER_TOML"
  backup "$GREETER_TOML"
  as_root $SUDO python3 "$TMP_PY" "$GREETER_TOML" "$SESSION_NAME"
else
  warn "Skipping $GREETER_TOML (noctalia-greeter not installed)."
fi

# ---------------------------------------------------------------- verify
if [ "$DRY_RUN" -eq 0 ]; then
  sh -n "$WRAPPER" || die "Wrapper syntax check failed."
  [ -x "$WRAPPER" ] || die "$WRAPPER is not executable."
  [ -f "$SESSION_FILE" ] || die "$SESSION_FILE was not created."

  if command -v desktop-file-validate >/dev/null 2>&1; then
    # DesktopNames is a session-entry extension; the packaged hyprland.desktop
    # produces the same non-fatal warning, so do not fail on it.
    desktop-file-validate "$SESSION_FILE" >/dev/null 2>&1 || true
  fi

  if [ "$HAVE_NOCTALIA" -eq 1 ] && command -v noctalia-greeter >/dev/null 2>&1; then
    if noctalia-greeter sessions 2>/dev/null | grep -Fxq "$SESSION_NAME"; then
      say "Greeter sees session: $SESSION_NAME"
    else
      warn "The greeter does not list '$SESSION_NAME' yet; check $SESSION_FILE."
    fi

    parsed="$($SUDO python3 -c 'import sys,tomllib; d=tomllib.load(open(sys.argv[1],"rb")); print(d.get("session",{}).get("default",""))' "$GREETER_TOML" 2>/dev/null || true)"
    if [ "$parsed" = "$SESSION_NAME" ]; then
      say "Greeter default: $parsed"
    else
      warn "Could not verify greeter.toml default (got: ${parsed:-empty})."
    fi
  fi
fi

# ---------------------------------------------------------------- summary
cat <<EOF

Installed:
  $WRAPPER
  $SESSION_FILE
Configured:
  $GREETER_TOML
    [session]
    default = "$SESSION_NAME"

Log:
  ~/.cache/start-hyprland.log   (truncated at each quiet-session login)
  /run/user/\$UID/hypr/...      (Hyprland's own runtime log)

Next:
  Log out and back in. No reboot is needed. The greeter should preselect
  "$SESSION_NAME" without any manual selection.

Verify after login:
  journalctl -b --no-pager | grep start_session | tail -n 1
  ls -l /proc/\$(pgrep -x Hyprland)/fd/1

Expected:
  start_session session='$SESSION_NAME' cmd='$WRAPPER'
  fd/1 -> /home/<user>/.cache/start-hyprland.log
EOF

if [ "${#BACKUPS[@]}" -gt 0 ]; then
  printf '\nBackups:\n'
  printf '  %s\n' "${BACKUPS[@]}"
fi

cat <<EOF

Rollback:
  ${SUDO:+sudo }rm -f "$WRAPPER" "$SESSION_FILE"
EOF

if [ "$HAVE_NOCTALIA" -eq 1 ]; then
  if [ -n "$GREETER_BACKUP" ]; then
    cat <<EOF
  # Restore the previous greeter default:
  ${SUDO:+sudo }cp -a "$GREETER_BACKUP" "$GREETER_TOML"
EOF
  else
    cat <<EOF
  # No greeter.toml backup was made (the file did not exist before this run).
EOF
  fi
fi
