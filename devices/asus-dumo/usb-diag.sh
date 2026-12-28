#!/usr/bin/env bash
# Diagnose USB-C devices that are not detected, such as a keyboard or a dock.
# Prints the kernel's messages and the port's state while you plug and unplug
# the device as prompted, then resets the port's controller and tries again.
# It takes about three minutes. Try another cable first: a bad one also shows
# up as USB `-71` errors.
#
# Usage: copy it to the tablet, then, from a computer, over SSH:
#   ssh -t user@tablet sudo bash usb-diag.sh | tee usb-diag.txt
# Use Wi-Fi for that: the reset disconnects everything on the USB-C port.
set -u

[ "$(id -u)" = 0 ] || { echo "ERROR: run this as root" >&2; exit 1; }

DYNDBG=/sys/kernel/debug/dynamic_debug/control
CTRL=usb@fe800000   # dwc3 glue node for the USB-C port
[ -e /sys/bus/platform/devices/$CTRL ] || { echo "ERROR: $CTRL not found, is this an asus-dumo?" >&2; exit 1; }

mountpoint -q /sys/kernel/debug || mount -t debugfs none /sys/kernel/debug

driver_messages() { # $1 = +p (on) or -p (off)
  local f
  for f in phy-rockchip-inno-usb2.c phy-rockchip-typec.c extcon-usbc-cros-ec.c drd.c dwc3-of-simple.c; do
    echo "file $f $1" 2>/dev/null > "$DYNDBG" || echo "(no debug messages available for $f)"
  done
}
trap 'driver_messages -p >/dev/null 2>&1' EXIT

state() {
  echo "-- extcon: $(cat /sys/class/extcon/*/state 2>/dev/null | tr '\n' ' ')"
  echo "-- role: $(cat /sys/class/usb_role/*/role 2>/dev/null)"
  local found='' p name
  while read -r p; do
    name=$(cat "$p" 2>/dev/null) || continue
    case "$name" in *"Host Controller"*) continue ;; esac
    echo "-- USB-C device: $name"
    found=1
  done < <(find /sys/devices/platform/$CTRL/ -name product 2>/dev/null)
  [ -n "$found" ] || echo "-- USB-C device: (none)"
}

step() { # $1 = seconds to watch kernel messages for, $2 = instruction
  printf '\n>>> %s\n    (watching kernel messages for %s seconds)\n\n' "$2" "$1"
  timeout "$1" dmesg -W || true
  state
}

driver_messages +p
state

step 30 "STEP 1: Unplug the device, wait 3 seconds and plug it back in."
step 30 "STEP 2: Unplug it, turn the USB-C plug over at the tablet's end and plug it back in."
step 30 "STEP 3: Unplug it and plug it back in, the same way up as in step 2."

driver=$(readlink -f /sys/bus/platform/devices/$CTRL/driver)
if [ -e "$driver/unbind" ]; then
  printf '\n>>> STEP 4: Resetting the USB-C controller. Leave the device plugged in.\n\n'
  # Watch from before the reset, to catch its messages too.
  timeout 20 dmesg -W &
  watcher=$!
  sleep 1
  echo "$CTRL" > "$driver/unbind" && echo "-- controller unbound"
  sleep 2
  echo "$CTRL" > "$driver/bind" && echo "-- controller bound again"
  wait "$watcher"
  state
  step 30 "STEP 5: Unplug the device and plug it back in."
else
  echo "-- no driver is bound to $CTRL, skipping the reset"
fi

printf '\n== Done.\n'
