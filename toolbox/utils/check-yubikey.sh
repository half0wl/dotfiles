#!/usr/bin/env bash
#
# check-yubikey.sh
# https://github.com/half0wl/dotfiles
#
# Print information about every connected YubiKey: model, serial, firmware,
# form factor, enabled applications, and the state of each application.
#
# Needs `ykman` (yubikey-manager). Everything comes from its read-only `info`
# commands. Never asks for a PIN or touches stored credentials.
#
# For each key it prints:
#
#   - Device: `ykman info`, plus `ykman fido info` (AAGUID, PIN state).
#   - Applications: `ykman <app> info` for each app in `ccid_apps`. These
#     talk to the key as a smart card, which needs `pcscd` running. Without
#     it they are skipped with one note.
#
# A key only shows up if its serial number is visible over USB. Keys that hide
# it (Security Key series, or serial visibility turned off) are still shown
# when they are the only key plugged in.
#
# Usage:
#
#   ./check-yubikey.sh
#
# Set `NO_COLOR=1` to turn colors off.
#
# Example Output:
#
#   ./check-yubikey.sh
#
#     ━━ YubiKey 5C NFC · 24615466 ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
#
#       DEVICE
#       Device type:            YubiKey 5C NFC
#       Serial number:          24615466
#       Firmware version:       5.4.3
#       Form factor:            Keychain (USB-C)
#       Enabled USB interfaces: OTP, FIDO, CCID
#       NFC transport is enabled
#
#       APPLICATIONS            USB     NFC
#       Yubico OTP              Enabled Enabled
#       FIDO U2F                Enabled Enabled
#       FIDO2                   Enabled Enabled
#       ...
#
#       FIDO
#       AAGUID:             2fc0579f-8113-47ea-b116-bb5a8db9202a
#       PIN:                Not set
#       Minimum PIN length: 4
#
#       Smart card reader unavailable, so skipped: OTP, PIV, OpenPGP, OATH, YubiHSM Auth.
#       Start pcscd, and make sure nothing else (e.g. gpg's scdaemon) holds the key.
#
set -euo pipefail

# ---------------------------------------------------------------------------
# Settings
# ---------------------------------------------------------------------------

# Applications read over the smart card interface: `ykman <app> info`, with
# the heading to show for each.
ccid_apps=(otp piv openpgp oath hsmauth)

ccid_app_title() {
  case "$1" in
  otp) echo "OTP" ;;
  piv) echo "PIV" ;;
  openpgp) echo "OpenPGP" ;;
  oath) echo "OATH" ;;
  hsmauth) echo "YubiHSM Auth" ;;
  esac
}

# Width of the heading rule.
rule_width=60

# ---------------------------------------------------------------------------
# Arguments
# ---------------------------------------------------------------------------

prog="./$(basename -- "$0")"

usage_error() {
  echo "$prog: $*" >&2
  echo "Try '$prog --help' for more information." >&2
  exit 2
}

show_help() {
  cat <<EOF
Usage: $prog

Print information about every connected YubiKey: model, serial, firmware,
form factor, enabled applications, and the state of each application.

Needs ykman. Application details need pcscd running.

Set NO_COLOR=1 to turn colors off.

<https://github.com/half0wl/dotfiles>
EOF
  exit 0
}

for arg in "$@"; do
  case "$arg" in
  -h | --help) show_help ;;
  *) usage_error "unexpected argument '$arg'" ;;
  esac
done

if ! command -v ykman >/dev/null 2>&1; then
  echo "$prog: ykman is required but not installed (yubikey-manager)" >&2
  exit 2
fi

# ---------------------------------------------------------------------------
# Output
# ---------------------------------------------------------------------------

if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
  bold=$'\033[1m' dim=$'\033[2m' reset=$'\033[0m'
  red=$'\033[31m' yellow=$'\033[33m' cyan=$'\033[36m'
else
  bold="" dim="" reset="" red="" yellow="" cyan=""
fi

repeat() {
  local i
  for ((i = 0; i < $2; i++)); do
    printf '%s' "$1"
  done
}

# A heading with a rule running out to the right: `━━ foo ━━━━━━━━`.
heading() {
  printf '\n  %s━━%s %s%s%s %s' "$dim" "$reset" "$bold$cyan" "$1" "$reset" "$dim"
  repeat '━' $((rule_width - ${#1} - 4))
  printf '%s\n' "$reset"
}

section() {
  printf '\n    %s%s%s\n' "$dim" "$1" "$reset"
}

# Indents ykman's output under a section and drops its trailing padding.
indent() {
  sed -e 's/[[:space:]]*$//' -e '/./s/^/    /'
}

# Prints each argument as a line of one yellow block.
note() {
  local line
  printf '\n'
  for line in "$@"; do
    printf '    %s%s%s\n' "$yellow" "$line" "$reset"
  done
}

error() {
  printf '    %s%s%s\n' "$red" "$1" "$reset"
}

# ---------------------------------------------------------------------------
# Checks
# ---------------------------------------------------------------------------

# Runs `ykman [-d serial] <args>`. With no serial, ykman picks the only key.
yk() {
  local serial=$1
  shift
  if [ -n "$serial" ]; then
    ykman --device "$serial" "$@" </dev/null 2>&1
  else
    ykman "$@" </dev/null 2>&1
  fi
}

# The smart card reader is missing when pcscd isn't running, or when another
# process (gpg's scdaemon, a browser) holds the key exclusively.
reader_unavailable() {
  grep -qi 'reader unavailable\|no smart.card\|failed to connect' <<<"$1"
}

show_key() {
  local serial=$1
  local info model output app skipped=()

  if ! info=$(yk "$serial" info); then
    heading "YubiKey${serial:+ · $serial}"
    error "$info"
    return
  fi

  model=$(sed -n 's/^Device type:[[:space:]]*//p' <<<"$info" | sed 's/[[:space:]]*$//')
  heading "${model:-YubiKey}${serial:+ · $serial}"

  section "DEVICE"
  indent <<<"$info"

  section "FIDO"
  if output=$(yk "$serial" fido info); then
    indent <<<"$output"
  else
    error "$output"
  fi

  for app in "${ccid_apps[@]}"; do
    if output=$(yk "$serial" "$app" info); then
      section "$(ccid_app_title "$app" | tr '[:lower:]' '[:upper:]')"
      indent <<<"$output"
    elif reader_unavailable "$output"; then
      skipped+=("$(ccid_app_title "$app")")
    else
      section "$(ccid_app_title "$app" | tr '[:lower:]' '[:upper:]')"
      error "$output"
    fi
  done

  if [ ${#skipped[@]} -gt 0 ]; then
    local list
    list=$(printf '%s, ' "${skipped[@]}")
    note "Smart card reader unavailable, so skipped: ${list%, }." \
      "Start pcscd, and make sure nothing else (e.g. gpg's scdaemon) holds the key."
  fi
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------

keys=$(ykman list </dev/null 2>/dev/null || true)
if [ -z "$keys" ]; then
  echo "$prog: no YubiKey found" >&2
  exit 1
fi

serials=$(ykman list --serials </dev/null 2>/dev/null || true)
key_count=$(grep -c . <<<"$keys")
serial_count=$(grep -c . <<<"$serials" || true)

if [ "$serial_count" -eq 0 ] && [ "$key_count" -eq 1 ]; then
  # One key with a hidden serial: ykman can still pick it without -d.
  show_key ""
else
  while IFS= read -r serial; do
    if [ -n "$serial" ]; then
      show_key "$serial"
    fi
  done <<<"$serials"
fi

if [ "$key_count" -gt "$serial_count" ] && [ "$key_count" -gt 1 ]; then
  note "$((key_count - serial_count)) key(s) hide their serial and can't be told apart. Plug them in one at a time."
fi
echo
