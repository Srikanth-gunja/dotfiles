#!/usr/bin/env bash
# lib/common.sh — shared helpers for the dotfiles installer.
#
# Sourced by install.sh. Keeps output, prompts, state tracking and the
# Retry / Skip / Abort loop in one place so the step functions stay readable.
#
# State lives in ~/.local/state/dotfiles-install:
#   state                       one "<step>=<status>" line per step
#   install-<timestamp>.log     full transcript
#   backups/                    timestamped copies made by the scripts
#
# Statuses:
#   ok        step completed
#   skipped   user chose to skip it
#   failed    step failed and the user aborted, or --yes was used
#
# Completed steps are not repeated on the next run; use --fresh or
# --only <id> to force them.

# Guard against double-sourcing.
[ -n "${_DOTFILES_COMMON_SH:-}" ] && return 0
_DOTFILES_COMMON_SH=1

STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles-install"
STATE_FILE="$STATE_DIR/state"
BACKUP_DIR="$STATE_DIR/backups"

# ---------------------------------------------------------------- output
if [ -t 1 ] && [ "${NO_COLOR:-}" = "" ]; then
  C_RESET=$'\033[0m'
  C_RED=$'\033[1;31m'
  C_GREEN=$'\033[1;32m'
  C_YELLOW=$'\033[1;33m'
  C_BLUE=$'\033[1;34m'
  C_DIM=$'\033[2m'
else
  C_RESET="" C_RED="" C_GREEN="" C_YELLOW="" C_BLUE="" C_DIM=""
fi

say()     { printf '%s==>%s %s\n' "$C_GREEN" "$C_RESET" "$*"; }
info()    { printf '%s::%s %s\n' "$C_BLUE" "$C_RESET" "$*"; }
warn()    { printf '%s[!]%s %s\n' "$C_YELLOW" "$C_RESET" "$*" >&2; }
error()   { printf '%s[ERROR]%s %s\n' "$C_RED" "$C_RESET" "$*" >&2; }
dim()     { printf '%s%s%s\n' "$C_DIM" "$*" "$C_RESET"; }
section() {
  printf '\n%s── %s ──%s\n' "$C_BLUE" "$*" "$C_RESET"
}

die() {
  error "$*"
  exit 1
}

# ask_yes_no <prompt> [default: n|y]
# Non-interactive stdin falls back to the default.
ask_yes_no() {
  local prompt="$1" default="${2:-n}" reply hint
  if [ "$default" = "y" ]; then hint="[Y/n]"; else hint="[y/N]"; fi
  if [ ! -t 0 ]; then
    [ "$default" = "y" ]
    return
  fi
  printf '%s %s ' "$prompt" "$hint"
  read -r reply || reply=""
  [ -n "$reply" ] || reply="$default"
  case "$reply" in
    y|Y|yes|YES|Yes) return 0 ;;
    *) return 1 ;;
  esac
}

# ---------------------------------------------------------------- commands
# run / run_sudo print the command in a dry run instead of executing it.
run() {
  if [ "${DRY_RUN:-0}" -eq 1 ]; then
    say "would run: $*"
    return 0
  fi
  "$@"
}

run_sudo() {
  if [ "${DRY_RUN:-0}" -eq 1 ]; then
    say "would run: sudo $*"
    return 0
  fi
  sudo "$@"
}

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || die "Required command not found: $1"
}

is_arch() {
  [ -f /etc/arch-release ] && return 0
  command -v pacman >/dev/null 2>&1
}

# write_if_missing <path>
# Reads a heredoc from stdin. Existing files are left untouched (the repo is
# the source of truth and configs/link.sh manages live paths).
write_if_missing() {
  local path="$1"
  if [ -e "$path" ]; then
    info "Keeping existing $path"
    cat >/dev/null
    return 0
  fi
  if [ "${DRY_RUN:-0}" -eq 1 ]; then
    say "would create $path"
    cat >/dev/null
    return 0
  fi
  mkdir -p "$(dirname "$path")"
  cat >"$path"
  info "Created $path"
}

# ---------------------------------------------------------------- state
state_clear() {
  if [ "${DRY_RUN:-0}" -eq 1 ]; then
    say "would clear $STATE_FILE"
    return 0
  fi
  rm -f "$STATE_FILE"
}

state_get() { # state_get <id> -> status or nothing
  [ -f "$STATE_FILE" ] || return 0
  awk -F= -v key="$1" '$1 == key { print $2; exit }' "$STATE_FILE"
}

state_mark() { # state_mark <id> <status>
  local id="$1" status="$2"
  [ "${DRY_RUN:-0}" -eq 1 ] && return 0
  mkdir -p "$STATE_DIR"
  touch "$STATE_FILE"
  if grep -q "^${id}=" "$STATE_FILE"; then
    # Rewrite in place without sed -i portability worries.
    local tmp
    tmp="$(mktemp "$STATE_FILE.XXXXXX")"
    awk -F= -v key="$id" -v val="$status" '
      BEGIN { done = 0 }
      $1 == key { print key "=" val; done = 1; next }
      { print }
      END { if (!done) print key "=" val }
    ' "$STATE_FILE" >"$tmp"
    mv "$tmp" "$STATE_FILE"
  else
    printf '%s=%s\n' "$id" "$status" >>"$STATE_FILE"
  fi
}

# ---------------------------------------------------------------- step loop
# run_step <id> <title> <function> [force]
#
# force=1 reruns even a step already marked ok (used by --only and --dry-run).
# The per-step confirmation is still shown unless --yes was passed.
run_step() {
  local id="$1" title="$2" func="$3" force="${4:-0}"
  local status rc choice

  status="$(state_get "$id")"
  if [ "$force" -eq 0 ] && [ "$status" = "ok" ]; then
    say "Skipping '$title' (already completed; use --only $id or --fresh to rerun)."
    return 0
  fi

  if [ "${ASSUME_YES:-0}" -eq 0 ]; then
    if ! ask_yes_no "Run this step: $title?" y; then
      warn "Skipped: $title"
      state_mark "$id" skipped
      return 0
    fi
  fi

  while :; do
    rc=0
    "$func" || rc=$?
    if [ "$rc" -eq 0 ]; then
      state_mark "$id" ok
      return 0
    fi

    if [ "${DRY_RUN:-0}" -eq 1 ]; then
      error "Step failed in dry run: $title (exit $rc)"
      return "$rc"
    fi

    if [ "${ASSUME_YES:-0}" -eq 1 ]; then
      error "Step failed: $title (exit $rc); aborting because --yes was given."
      state_mark "$id" failed
      return "$rc"
    fi

    printf '\n%s[!]%s Step failed: %s (exit %s)\n' \
      "$C_YELLOW" "$C_RESET" "$title" "$rc"
    printf '    [r]etry  [s]kip  [a]bort  (default: retry) '
    read -r choice || choice=""
    case "$choice" in
      s|S|skip)
        warn "Skipped after failure: $title"
        state_mark "$id" skipped
        return 0
        ;;
      a|A|abort)
        state_mark "$id" failed
        error "Aborted at: $title"
        return "$rc"
        ;;
      *)
        say "Retrying: $title"
        ;;
    esac
  done
}
