#!/usr/bin/env bash
# 10-quiet-boot.sh
#
# Hide the boot console text on Arch Linux: no kernel log spam, no systemd
# status lines, no udev messages. Supports the two layouts this repo targets:
#
#   1. UKI (Unified Kernel Image) + mkinitcpio
#        /etc/kernel/cmdline is backed up, the quiet tokens are appended to
#        its line, and the UKIs are rebuilt with `mkinitcpio -P`.
#
#   2. systemd-boot loader entries
#        /boot/loader/entries/*.conf and /efi/loader/entries/*.conf are backed
#        up, and the tokens are appended to each existing `options` line
#        (a new options line is added when an entry has none).
#
# The script is idempotent: tokens already present are not duplicated, and the
# UKI is not rebuilt when nothing changed. It does NOT partition, format,
# reinstall or reconfigure any bootloader, and it does not touch btrfs.
#
# GRUB and unknown layouts are detected and reported with exact manual
# instructions instead of being edited automatically.
#
# Run as your normal user (it uses sudo):
#   ~/dotfiles/scripts/10-quiet-boot.sh
#   ~/dotfiles/scripts/10-quiet-boot.sh --dry-run
#
# Or as root:
#   sudo ~/dotfiles/scripts/10-quiet-boot.sh
#
# After it succeeds: reboot, then check:
#   cat /proc/cmdline
#
# Override the tokens if you want a different set:
#   QUIET_TOKENS="quiet loglevel=3" ~/dotfiles/scripts/10-quiet-boot.sh

set -euo pipefail

TOKENS="${QUIET_TOKENS:-quiet loglevel=3 systemd.show_status=auto rd.udev.log_level=3}"
TS="$(date +%Y%m%d-%H%M%S)"
DRY_RUN=0
BACKUPS=()
UKI_CMDLINE="/etc/kernel/cmdline"
UKI_BACKUP_DIR="/var/backups/quiet-boot-$TS"
PROCESSED=0
CHANGED=0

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

# Files under /boot (the ESP) are usually root-only, so every check on them
# must go through sudo.
root_test() {
  if [ "$(id -u)" -eq 0 ]; then
    test "$@"
  else
    $SUDO test "$@"
  fi
}

# Run the helper with python3 directly when the file is readable, so a dry run
# does not prompt for a sudo password.
run_py() {
  if [ "$(id -u)" -eq 0 ] || [ -r "$2" ]; then
    python3 "$TMP_PY" "$@"
  else
    $SUDO python3 "$TMP_PY" "$@"
  fi
}

run_root_shell() {
  if [ "$(id -u)" -eq 0 ]; then
    bash -c "$1" _ "${@:2}"
  else
    $SUDO bash -c "$1" _ "${@:2}"
  fi
}

# List loader entries in a directory that may not be readable by the user.
list_loader_entries() {
  local d="$1"
  if [ "$DRY_RUN" -eq 1 ] && [ "$(id -u)" -ne 0 ]; then
    # Avoid a sudo prompt during a pure dry run; best effort only.
    find "$d" -maxdepth 1 -name '*.conf' -printf '%p\n' 2>/dev/null | sort || true
    return 0
  fi
  root_test -d "$d" || return 0
  run_root_shell 'find "$1" -maxdepth 1 -name "*.conf" -printf "%p\n" 2>/dev/null | sort' "$d"
}

backup() {
  local f="$1"
  local b="$f.bak.$TS"
  if [ "$DRY_RUN" -eq 1 ]; then
    say "would back up $f -> $b"
    return 0
  fi
  as_root $SUDO cp -a "$f" "$b"
  say "backed up $f -> $b"
  BACKUPS+=("$b")
}

# ---------------------------------------------------------------- temp helpers
TMP_PY="$(mktemp)"
cleanup() { rm -f "$TMP_PY"; }
trap cleanup EXIT

cat >"$TMP_PY" <<'PY'
import re
import sys

kind, path, tokens, mode = sys.argv[1], sys.argv[2], sys.argv[3].split(), sys.argv[4]
original = open(path, "r", encoding="utf-8").read()


def append_tokens(text):
    changed = False
    have = text.split()
    for tok in tokens:
        if tok not in have:
            text += " " + tok
            changed = True
    return text, changed


if kind == "cmdline":
    new = original
    body = original.rstrip("\n")
    body, changed = append_tokens(body)
    if body != original.rstrip("\n"):
        new = body + ("\n" if original.endswith("\n") else "")
else:
    lines = original.splitlines(True)
    out = []
    found = False
    changed = False
    for line in lines:
        m = re.match(r"^(\s*options)([^\n]*)(\n?)$", line)
        if m:
            found = True
            rest = m.group(2)
            tail = "" if rest == rest.rstrip(" \t") else rest[len(rest.rstrip(" \t")):]
            rest_core = rest.rstrip(" \t")
            changed_here = False
            have = rest_core.split()
            for tok in tokens:
                if tok not in have:
                    rest_core += " " + tok
                    have.append(tok)
                    changed_here = True
            if changed_here:
                changed = True
                line = m.group(1) + rest_core + tail + m.group(3)
        out.append(line)
    if not found:
        if out and not out[-1].endswith("\n"):
            out[-1] += "\n"
        out.append("options " + " ".join(tokens) + "\n")
        changed = True
    new = "".join(out)

if new == original:
    print("unchanged")
    sys.exit(0)

if mode == "write":
    with open(path, "w", encoding="utf-8") as f:
        f.write(new)
print("changed")
PY

# ---------------------------------------------------------------- environment
# Prompt for the sudo password once, before touching anything, unless we are
# already root or doing a dry run.
if [ "$DRY_RUN" -eq 0 ] && [ "$(id -u)" -ne 0 ]; then
  $SUDO -v || die "sudo authentication failed."
fi

# ---------------------------------------------------------------- detection
UKI_LAYOUT=0
if [ -f "$UKI_CMDLINE" ]; then
  if grep -lsE '^[[:space:]]*(default_uki|fallback_uki)=' /etc/mkinitcpio.d/*.preset >/dev/null 2>&1; then
    UKI_LAYOUT=1
  elif [ "$DRY_RUN" -eq 0 ] && root_test -e /boot/EFI/Linux; then
    UKI_LAYOUT=1
  fi
fi

LOADER_LAYOUT=0
for d in /boot/loader/entries /efi/loader/entries; do
  if [ "$DRY_RUN" -eq 1 ] && [ "$(id -u)" -ne 0 ]; then
    [ -d "$d" ] && LOADER_LAYOUT=1
  elif root_test -d "$d"; then
    LOADER_LAYOUT=1
  fi
done

say "Kernel tokens: $TOKENS"

# ---------------------------------------------------------------- UKI path
if [ "$UKI_LAYOUT" -eq 1 ]; then
  PROCESSED=1
  say "UKI layout detected ($UKI_CMDLINE + mkinitcpio UKI)"

  result="$(run_py cmdline "$UKI_CMDLINE" "$TOKENS" check)"
  if [ "$result" = "unchanged" ]; then
    say "$UKI_CMDLINE already contains all quiet tokens."
  else
    if [ "$DRY_RUN" -eq 1 ]; then
      say "would update $UKI_CMDLINE"
      say "would back up UKIs to $UKI_BACKUP_DIR and run: mkinitcpio -P"
    else
      command -v mkinitcpio >/dev/null 2>&1 \
        || die "mkinitcpio not found; update $UKI_CMDLINE and rebuild your UKI manually."
      backup "$UKI_CMDLINE"
      $SUDO python3 "$TMP_PY" cmdline "$UKI_CMDLINE" "$TOKENS" write >/dev/null
      echo
      echo "--- $UKI_CMDLINE diff ---"
      $SUDO diff -u "$UKI_CMDLINE.bak.$TS" "$UKI_CMDLINE" || true
      echo

      as_root $SUDO mkdir -p "$UKI_BACKUP_DIR"
      run_root_shell '
        shopt -s nullglob
        f=(/boot/EFI/Linux/*.efi)
        if [ ${#f[@]} -gt 0 ]; then
          cp -a "${f[@]}" "$1"/
          ls -la "$1"
        else
          echo "WARN: no /boot/EFI/Linux/*.efi found to back up"
        fi
      ' "$UKI_BACKUP_DIR"
      BACKUPS+=("$UKI_BACKUP_DIR (UKI copies)")

      say "Rebuilding UKIs: mkinitcpio -P"
      $SUDO mkinitcpio -P
      CHANGED=1
    fi
  fi
fi

# ---------------------------------------------------------------- loader entries
if [ "$LOADER_LAYOUT" -eq 1 ]; then
  PROCESSED=1
  found_any=0
  for d in /boot/loader/entries /efi/loader/entries; do
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      found_any=1
      if [ "$(id -u)" -eq 0 ] || [ -r "$f" ]; then
        result="$(python3 "$TMP_PY" loader "$f" "$TOKENS" check)"
      else
        result="$($SUDO python3 "$TMP_PY" loader "$f" "$TOKENS" check)"
      fi
      if [ "$result" = "unchanged" ]; then
        say "$f already contains all quiet tokens."
      elif [ "$DRY_RUN" -eq 1 ]; then
        say "would update $f"
      else
        backup "$f"
        $SUDO python3 "$TMP_PY" loader "$f" "$TOKENS" write >/dev/null
        echo
        echo "--- $f diff ---"
        $SUDO diff -u "$f.bak.$TS" "$f" || true
        echo
        CHANGED=1
      fi
    done < <(list_loader_entries "$d")
  done
  if [ "$found_any" -eq 0 ]; then
    warn "A loader/entries directory exists but contains no *.conf entries."
  fi
fi

if [ "$PROCESSED" -eq 1 ] && [ "$CHANGED" -eq 1 ]; then
  :
elif [ "$PROCESSED" -eq 1 ]; then
  say "Nothing to change; quiet boot is already configured."
fi

# ---------------------------------------------------------------- GRUB / unknown
if [ "$PROCESSED" -eq 0 ]; then
  GRUB=0
  if [ "$DRY_RUN" -eq 1 ] && [ "$(id -u)" -ne 0 ]; then
    [ -e /boot/grub/grub.cfg ] || [ -e /efi/grub/grub.cfg ] && GRUB=1
  elif root_test -e /boot/grub/grub.cfg || root_test -e /efi/grub/grub.cfg; then
    GRUB=1
  fi

  if [ "$GRUB" -eq 1 ]; then
    warn "GRUB detected; not editing it automatically."
    cat <<EOF

Add the tokens to the GRUB kernel command line manually:

  1. Edit /etc/default/grub and put them inside the quoted value, e.g.:

       GRUB_CMDLINE_LINUX_DEFAULT="loglevel=3 quiet systemd.show_status=auto rd.udev.log_level=3"

  2. Regenerate the config (path may be /boot/grub/grub.cfg):

       sudo grub-mkconfig -o /boot/grub/grub.cfg

  3. Reboot and check:

       cat /proc/cmdline

EOF
  else
    warn "No UKI, systemd-boot loader entries, or GRUB config found."
    warn "This script does not know your bootloader; nothing was changed."
  fi
  die "Quiet boot was not configured."
fi

# ---------------------------------------------------------------- summary
cat <<EOF

Kernel tokens: $TOKENS

Next:
  Reboot, then verify:
    cat /proc/cmdline
  Expected to end with:
    $TOKENS

If the screen is still noisy after reboot:
  - Check that the active boot entry is the one this script edited.
  - For a UKI setup, confirm the UKI was rebuilt:
      mkinitcpio -P
  - Some firmware/GPU drivers print before the kernel takes over; that text
    cannot be hidden with kernel options.
EOF

if [ "${#BACKUPS[@]}" -gt 0 ]; then
  printf '\nBackups:\n'
  printf '  %s\n' "${BACKUPS[@]}"
fi

if [ "$DRY_RUN" -eq 1 ]; then
  cat <<EOF

Dry run only: nothing was written. Re-run without --dry-run to apply.
EOF
elif [ "$CHANGED" -eq 1 ]; then
  cat <<EOF

Rollback:
  Restore the .bak.<timestamp> copies listed above.
EOF
  if [ "$UKI_LAYOUT" -eq 1 ]; then
    cat <<EOF

  UKI cmdline and image rollback:
    ${SUDO:+sudo }cp -a "$UKI_CMDLINE.bak.$TS" "$UKI_CMDLINE"
    ${SUDO:+sudo }cp -a "$UKI_BACKUP_DIR"/*.efi /boot/EFI/Linux/
    ${SUDO:+sudo }mkinitcpio -P
EOF
  fi
else
  cat <<EOF

No changes were made.
EOF
fi
