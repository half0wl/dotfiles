#!/usr/bin/env bash
# https://github.com/half0wl/dotfiles
#
# adjust-corsair-ram-rgb.sh
#
# Set the lighting of Corsair Vengeance RGB DDR5 sticks: off, one fixed
# colour, or back to the rainbow they ship with. The sticks store the
# setting themselves, so one run is enough; nothing is left running.
#
# Usage:
#   ./adjust-corsair-ram-rgb.sh --color=COLOR [--dry-run] [--yes]
#
#   --color=off       lights off
#   --color=blue      a named colour (the list is in Settings below)
#   --color=ff8000    any colour, as RRGGBB hex
#   --color=default   the rainbow wave the sticks ship with
#
# What a run does:
#   1. Checks that the kernel drives the SMBus controller the sticks sit
#      on. If the firmware's ACPI tables block the driver (Gigabyte
#      boards do this), it shows the kernel log lines and offers the
#      kernel parameter that lets the driver in. Reboot, then run again.
#   2. Installs OpenRGB from upstream's .debs if missing (Debian 13 has
#      no package), each checked against the SHA-256 pinned below.
#   3. Runs OpenRGB once, as root, to write the setting to the sticks.
#
# Config (symlinked from conf/):
#   /etc/default/grub.d/smbus-acpi-lax.cfg   grub/smbus-acpi-lax.cfg
#                                            (only if step 1 needs it)
#   /etc/udev/rules.d/60-openrgb.rules       -> /dev/null (see Notes)
#
# Notes:
#   * Risk: the RAM's SPD chips (the data the firmware reads to train
#     memory) share the SMBus with the lighting. OpenRGB probing DDR5 has
#     corrupted SPD on some boards, which stops the machine from booting
#     until the SPD is rewritten (OpenRGB issue 4934). Every run probes;
#     the script asks before the first one.
#   * OpenRGB's package ships udev rules that give the logged-in user
#     raw access to every I2C bus and hundreds of USB devices. They are
#     masked: only this script, through sudo, talks to the SMBus. The
#     price: the OpenRGB GUI sees no devices as a normal user. Remove the
#     mask link and reboot to get that back.
#   * The upstream .debs are unsigned and published without checksums.
#     The hashes below are from the day they were added here: they catch
#     a changed download, not a bad original.
#   * Upgrade OpenRGB: bump the versions and hashes below, then
#     sudo apt remove openrgb and run again.
#   * Undo: --color=default, sudo apt remove openrgb, remove the links
#     above, sudo update-grub, reboot.

set -euo pipefail
# shellcheck source=../sh/_lib.sh
source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../sh/_lib.sh"

# ---------------------------------------------------------------------------
# Settings
# ---------------------------------------------------------------------------

# Colour names --color accepts, besides RRGGBB hex and "default".
declare -A COLORS=(
  [off]=000000 [black]=000000 [white]=ffffff
  [red]=ff0000 [green]=00ff00 [blue]=0000ff
  [cyan]=00ffff [magenta]=ff00ff [yellow]=ffff00
  [orange]=ff8000 [purple]=8000ff [pink]=ff4080
)

# The sticks as OpenRGB names them, and its lighting modes: one stored
# colour on every LED, and the effect the sticks ship with.
DEVICE="Corsair Vengeance RGB DDR5"
STATIC_MODE="custom"
DEFAULT_MODE="rainbow wave"
OPENRGB_CONF=/etc/openrgb

# The SMBus driver for AMD boards, and the name its adapters register
# under (/sys/bus/i2c/devices/i2c-*/name).
SMBUS_MODULE=i2c-piix4
SMBUS_NAME="SMBus PIIX4 adapter"

# What to do when ACPI blocks that driver.
KERNEL_PARAM=acpi_enforce_resources=lax
GRUB_SRC=grub/smbus-acpi-lax.cfg
GRUB_DST=/etc/default/grub.d/smbus-acpi-lax.cfg
GRUB_CFG=/boot/grub/grub.cfg

# The package's udev rules, masked (see Notes).
UDEV_MASK=/etc/udev/rules.d/60-openrgb.rules

CODEBERG=https://codeberg.org/OpenRGB
OPENRGB_URL="$CODEBERG/OpenRGB/releases/download/release_1.1"
OPENRGB_DEB=openrgb_1.1_amd64_trixie_8e16de2.deb
OPENRGB_SHA=45d1ecf6a5d7b8e309ec6edd45a5759eac4eff14101ed210a87b88d121747d25

HIDAPI_VER=0.15.0
HIDAPI_URL="$CODEBERG/hidapi-hotplug/releases/download"
HIDAPI_URL+="/hidapi-hotplug-$HIDAPI_VER"
HIDRAW_DEB="libhidapi-hotplug-hidraw0_${HIDAPI_VER}-1_trixie_amd64.deb"
HIDRAW_SHA=4c12ad429aad50b6e38ff7a04be37268a2401b76884d4067f70ed9df37ebbd2d
LIBUSB_DEB="libhidapi-hotplug-libusb0_${HIDAPI_VER}-1_trixie_amd64.deb"
LIBUSB_SHA=ff4c563d396a80acd876454bf831af3e6578e4bd1d0b5b47990f75e6577450a6

# "package|url|sha256", dependencies first. The last one is OpenRGB.
DEBS=(
  "libhidapi-hotplug-hidraw0|$HIDAPI_URL/$HIDRAW_DEB|$HIDRAW_SHA"
  "libhidapi-hotplug-libusb0|$HIDAPI_URL/$LIBUSB_DEB|$LIBUSB_SHA"
  "openrgb|$OPENRGB_URL/$OPENRGB_DEB|$OPENRGB_SHA"
)

# ---------------------------------------------------------------------------
# Arguments
# ---------------------------------------------------------------------------

COLOR="" # --color, as typed
MODE=""  # the OpenRGB mode it means
HEX=""   # and that mode's colour (empty for the default effect)
LABEL="" # how messages describe the choice

color_names() { printf '%s\n' "${!COLORS[@]}" | sort | paste -sd' ' -; }

parse_args() {
  local arg
  for arg in "${ARGS[@]}"; do
    case $arg in
      --color=?*) COLOR=${arg#--color=} ;;
      *) die "unknown argument: $arg (try --help)" ;;
    esac
  done
  [[ -n $COLOR ]] ||
    die "missing --color=COLOR: default, RRGGBB, or one of:" \
      "$(color_names)"
}

resolve_color() {
  local c=${COLOR,,}
  c=${c#\#}
  if [[ $c == default ]]; then
    MODE=$DEFAULT_MODE
    LABEL="default ($DEFAULT_MODE)"
    return 0
  fi
  if [[ $c =~ ^[a-z]+$ && -n ${COLORS[$c]:-} ]]; then
    HEX=${COLORS[$c]}
    LABEL="$c ($HEX)"
  elif [[ $c =~ ^[0-9a-f]{6}$ ]]; then
    HEX=$c
    LABEL=$HEX
  else
    die "unknown colour '$COLOR': use default, RRGGBB, or one of:" \
      "$(color_names)"
  fi
  MODE=$STATIC_MODE
}

# ---------------------------------------------------------------------------
# Steps
# ---------------------------------------------------------------------------

SMBUS_READY=0   # the kernel drives the SMBus controller right now
REBOOT_NEEDED=0 # the kernel parameter is set up but not booted yet

# Print the i2c bus of the SMBus adapter (e.g. i2c-14); fail if none.
smbus_adapter() {
  local f
  for f in /sys/bus/i2c/devices/i2c-*/name; do
    [[ -r $f && $(<"$f") == "$SMBUS_NAME"* ]] || continue
    basename "$(dirname "$f")"
    return 0
  done
  return 1
}

# This boot's kernel messages about the SMBus driver and ACPI conflicts.
# The journal, not dmesg: the boot messages may have left dmesg's buffer.
smbus_kernel_log() {
  sudo journalctl -k -b -q --no-pager -o cat |
    grep -iE 'piix4|conflicts with OpRegion|resource conflict' || true
}

check_smbus() {
  step "SMBus controller"
  local bus='' log line
  bus=$(smbus_adapter) || true
  if [[ -z $bus && ! -d /sys/module/${SMBUS_MODULE//-/_} ]]; then
    apply "load $SMBUS_MODULE" sudo modprobe "$SMBUS_MODULE"
    bus=$(smbus_adapter) || true
  fi
  if [[ -n $bus ]]; then
    ok "$SMBUS_NAME on $bus"
    SMBUS_READY=1
    return 0
  fi

  warn "no $SMBUS_NAME: the kernel is not driving the SMBus controller"
  log=$(smbus_kernel_log)
  if [[ -n $log ]]; then
    detail "kernel log:"
    while IFS= read -r line; do detail "  $line"; done <<<"$log"
  else
    detail "the kernel log says nothing about it"
  fi

  if [[ " $(</proc/cmdline) " == *" $KERNEL_PARAM "* ]]; then
    warn "already booted with $KERNEL_PARAM, so the cause is something" \
      "else; the lines above are the lead"
    return 0
  fi
  if ! grep -q 'conflicts with OpRegion' <<<"$log"; then
    warn "no ACPI conflict in the kernel log, so $KERNEL_PARAM would" \
      "not help. Check the firmware setup for an SMBus or SPD option"
    return 0
  fi

  info "the firmware's ACPI tables claim the controller's I/O ports, so" \
    "the driver backs off. $KERNEL_PARAM lets it in; firmware and" \
    "driver may then use the SMBus at the same time"
  if [[ ! -L $GRUB_DST ]] &&
    ! confirm "Add the kernel parameter $KERNEL_PARAM?" N; then
    skip "kernel parameter not added"
    return 0
  fi
  link_conf "$GRUB_SRC" "$GRUB_DST"
  if sudo grep -qs -- "$KERNEL_PARAM" "$GRUB_CFG"; then
    skip "boot menu already has $KERNEL_PARAM"
  else
    apply "rebuild the boot menu (update-grub)" sudo update-grub
  fi
  REBOOT_NEEDED=1
}

_install_pinned_deb() { # url sha256
  local tmp
  tmp=$(mktemp -d)
  curl -fsSL -o "$tmp/pkg.deb" "$1"
  echo "$2  $tmp/pkg.deb" | sha256sum --check --strict -
  chmod 755 "$tmp"
  chmod 644 "$tmp/pkg.deb"
  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y \
    --no-install-recommends "$tmp/pkg.deb"
  rm -rf -- "$tmp"
}

# Returns 1 if the user declines the first probe.
install_openrgb() {
  step "OpenRGB"
  local entry pkg url sha
  if ! pkg_installed "${DEBS[-1]%%|*}"; then
    info "OpenRGB probes the SMBus on every run; on some boards that" \
      "has corrupted the RAM's SPD data (see Notes in --help)"
    if ! confirm "Install OpenRGB and let it probe the SMBus?" N; then
      skip "OpenRGB not installed"
      return 1
    fi
  fi

  # Masked before the package arrives, so its rules never apply.
  LINK_CHANGED=0
  ensure_link /dev/null "$UDEV_MASK"
  if ((LINK_CHANGED)); then
    apply "reload udev rules" sudo udevadm control --reload
  fi

  for entry in "${DEBS[@]}"; do
    IFS='|' read -r pkg url sha <<<"$entry"
    if pkg_installed "$pkg"; then
      skip "$pkg already installed"
    else
      apply "install $pkg (${url##*/}, SHA-256 checked)" \
        _install_pinned_deb "$url" "$sha"
    fi
  done
}

_set_lighting() { # mode [hex]
  local out rc=0
  local -a args=(--noautoconnect --config "$OPENRGB_CONF")
  args+=(--device "$DEVICE" --mode "$1")
  [[ -z ${2:-} ]] || args+=(--color "$2")
  sudo modprobe --all i2c-dev "$SMBUS_MODULE"
  sudo mkdir -p "$OPENRGB_CONF"
  # offscreen: root has no display, and none is needed.
  out=$(sudo env QT_QPA_PLATFORM=offscreen openrgb "${args[@]}" 2>&1) ||
    rc=$?
  printf '%s\n' "$out"
  # A missing device or mode is only reported as text, not as an exit
  # code.
  if ((rc)) || grep -q '^Error' <<<"$out"; then return 1; fi
}

set_lighting() {
  step "Lighting"
  apply "set $DEVICE to $LABEL" _set_lighting "$MODE" "$HEX"
  ((DRY_RUN)) && return 0
  info "the sticks store this themselves: it should survive a power-off"
}

main() {
  lib_init "Corsair Vengeance RGB DDR5 lighting" "$@"
  parse_args
  resolve_color
  require_user
  require_debian13
  need_sudo
  require_cmd curl sha256sum journalctl

  check_smbus
  if ((REBOOT_NEEDED)); then
    warn "reboot to activate $KERNEL_PARAM, then run this again"
    return 0
  fi
  if ((!SMBUS_READY)); then
    skip "lighting not changed: it cannot be reached without the SMBus" \
      "controller"
    return 0
  fi
  if ! install_openrgb; then return 0; fi
  set_lighting
}

main "$@"
