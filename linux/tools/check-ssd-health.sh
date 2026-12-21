#!/usr/bin/env bash
# https://github.com/half0wl/dotfiles
#
# check-ssd-health.sh
#
# Read SMART health and lifetime counters for each NVMe controller.
# Data Units Read and Written include human-readable host I/O totals
# in brackets. Percentage Used estimates endurance consumed.
# An asterisk marks each matching row in the Critical Warning legend.
#
# Usage:
#   ./check-ssd-health.sh [--dry-run] [--yes]
#
# --dry-run lists the commands without sudo. --yes has no effect.
# Requires smartmontools (installed by sh/07-dev-toolshed.sh).
# Returns nonzero if a query fails or smartctl reports a problem.

set -euo pipefail
# shellcheck source=../sh/_lib.sh
source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../sh/_lib.sh"

show_warning_legend() {
  local pattern='^Critical Warning:[[:space:]]+(0x[[:xdigit:]]{2})[[:space:]]*$'
  local line value bit mask marker
  local -a warnings=(
    "Available spare capacity below threshold"
    "Temperature outside operating thresholds"
    "SSD reliability degraded"
    "Drive in read-only mode"
    "Volatile memory backup failed"
    "Persistent memory region read-only or unreliable"
  )

  while IFS= read -r line; do
    [[ $line =~ $pattern ]] || continue
    value=${BASH_REMATCH[1]}
    printf '\nCritical Warning %s (* = current)\n' "$value"
    marker=' '
    if ((value == 0)); then marker='*'; fi
    printf '  %s 0x00  No critical warnings\n' "$marker"
    for bit in "${!warnings[@]}"; do
      mask=$((1 << bit))
      marker=' '
      if ((value & mask)); then marker='*'; fi
      printf '  %s 0x%02X  %s\n' "$marker" "$mask" "${warnings[bit]}"
    done
    if ((value & 0xC0)); then
      printf '  * 0x%02X  Unrecognized warning bits\n' "$((value & 0xC0))"
    fi
    return 0
  done
  warn "Could not decode the SMART Critical Warning field"
}

main() {
  lib_init "NVMe SSD health" "$@"
  _QUIET_EXIT=1
  no_extra_args

  # Query each controller once, even when it exposes multiple namespaces.
  local controller device model report status=0
  shopt -s nullglob
  local -a controllers=(/sys/class/nvme/nvme[0-9]*)
  ((${#controllers[@]})) || die "no NVMe controllers found"
  [[ -x /usr/sbin/smartctl ]] || die "install smartmontools with sudo apt install smartmontools"

  for controller in "${controllers[@]}"; do
    device="/dev/${controller##*/}"
    read -r model < "$controller/model"
    step "$model ($device)"
    if ((DRY_RUN)); then
      info "sudo /usr/sbin/smartctl -H -A $device"
      continue
    fi

    # Preserve smartctl's exit bits and still report the remaining drives.
    report=$(sudo /usr/sbin/smartctl -H -A "$device") || status=$((status | $?))
    printf '%s\n' "$report"
    show_warning_legend <<< "$report"
  done
  return "$status"
}

main "$@"
