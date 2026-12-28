#!/usr/bin/env bash
# Write a disk image to an SD card (or other removable disk) and grow the root
# filesystem to fill it. Optionally add a Wi-Fi profile, so that the tablet
# joins the network on first boot without a keyboard.
#
# Usage:  devices/asus-dumo/flash-sd.sh [--wifi] /dev/sdX [build]
#   --wifi    afterwards, open a NetworkManager profile on the card in $EDITOR.
#             This keeps the password out of the Nix store.
#   /dev/sdX  the whole disk to ERASE, not a partition
#   build     a disk image, or a build that contains one; default ./result
# Run it as your user in a normal terminal: it asks for the sudo password.
#
# Needs e2fsprogs, util-linux and, for --wifi, a system using NetworkManager
# on the card.
set -euo pipefail

say() { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
die() { printf '\n\033[1;31mERROR: %s\033[0m\n' "$*" >&2; exit 1; }

WIFI=
if [ "${1:-}" = --wifi ]; then WIFI=1; shift; fi
[ $# -ge 1 ] && [ $# -le 2 ] || die "usage: $0 [--wifi] /dev/sdX [build]"
RESULT=${2:-./result}

DEV=$(readlink -e "$1") || die "$1 not found (is the card in the reader?)"
[ -b "$DEV" ] || die "$DEV is not a block device"
[ "$(lsblk -dno TYPE "$DEV")" != part ] || die "$DEV is a partition; give the whole disk"

IMG=$(readlink -e "$RESULT") || die "no build at $RESULT"
if [ -d "$IMG" ]; then IMG=$IMG/mobile-nixos-asus-dumo.img; fi
[ -f "$IMG" ] || die "disk image not found: $IMG"

mnt=
cleanup() {
  [ -n "$mnt" ] || return 0
  if mountpoint -q "$mnt"; then sudo umount "$mnt"; fi
  rmdir "$mnt"
}
trap cleanup EXIT

# Desktops auto-mount the card whenever they see a filesystem on it. Writing to
# it while it is mounted corrupts it, as unmounting writes stale metadata.
unmount_all() {
  udevadm settle || true
  local p
  for p in $(lsblk -lnpo NAME "$DEV"); do
    if findmnt -rn -S "$p" >/dev/null; then
      sudo umount --all-targets "$p"
      echo "unmounted $p"
    fi
  done
}

# Make the kernel use the partition table that is now on the disk. This fails
# while a partition is mounted, and the desktop can mount one at any moment.
reread_partitions() {
  local try
  for try in 1 2 3 4 5; do
    unmount_all
    if sudo blockdev --rereadpt "$DEV"; then
      unmount_all
      return
    fi
    sleep "$try"
  done
  die "$DEV stays in use, cannot reread its partition table"
}

# e2fsck exits with 1 when it fixed something. Higher is a real problem.
check_fs() {
  local rc=0
  sudo e2fsck -fp "$part" || rc=$?
  [ "$rc" -le 1 ] || die "e2fsck exited with $rc; see its output above"
}

size=$(lsblk -dbno SIZE "$DEV")
[ "$size" -gt 0 ] || die "$DEV has size 0: the card isn't in the reader"
[ "$size" -ge "$(stat -c %s "$IMG")" ] || die "$IMG doesn't fit on $DEV"
# Some built-in readers report their cards as not removable. The kernel tells SD
# cards from internal eMMC storage by the MMC device type.
if [ "$(lsblk -dno RM "$DEV" | xargs)" != 1 ] \
  && [ "$(cat "/sys/class/block/${DEV##*/}/device/type" 2>/dev/null)" != SD ]; then
  die "$DEV is not a removable disk, refusing to write"
fi
if lsblk -lno MOUNTPOINTS "$DEV" | grep -qxE '/|/boot(/.*)?|/nix(/.*)?|/home|\[SWAP\]'; then
  die "$DEV is in use by the running system, refusing to write"
fi

say "About to ERASE this disk and write $IMG"
lsblk -o NAME,SIZE,MODEL,LABEL,MOUNTPOINTS "$DEV"
read -rp $'\nType yes to continue: ' ok
[ "$ok" = yes ] || die "aborted, nothing written"

say "Writing the image"
unmount_all
sudo dd if="$IMG" of="$DEV" bs=4M conv=fsync status=progress
reread_partitions

# The tablet's stage-1 grows the filesystem on first boot, but not the partition.
say "Growing the root partition and filesystem"
part=$(lsblk -lnpo NAME,PARTLABEL "$DEV" | awk '$2=="NIXOS_SYSTEM" {print $1}')
[ -b "$part" ] || die "no NIXOS_SYSTEM partition on $DEV after writing"
partn=$(cat "/sys/class/block/${part##*/}/partition")
# Move the backup GPT to the real end of the disk first.
sudo sfdisk --relocate gpt-bak-std "$DEV"
echo ',+' | sudo sfdisk --no-reread -N "$partn" "$DEV"
reread_partitions
check_fs
sudo resize2fs "$part"
check_fs

if [ -n "$WIFI" ]; then
  say "Adding a Wi-Fi profile: fill in ssid= and psk=, save and quit"
  mnt=$(mktemp -d)
  sudo mount "$part" "$mnt"
  dir=$mnt/etc/NetworkManager/system-connections
  # NetworkManager ignores profiles that others can read.
  sudo install -d -m 700 "$dir"
  sudo install -m 600 /dev/stdin "$dir/wifi.nmconnection" <<'PROFILE'
[connection]
id=wifi
type=wifi
autoconnect=true

[wifi]
mode=infrastructure
ssid=YOUR-WIFI-NAME

[wifi-security]
# Use key-mgmt=sae for a WPA3-only network.
key-mgmt=wpa-psk
psk=YOUR-WIFI-PASSWORD

[ipv4]
method=auto

[ipv6]
method=auto
PROFILE
  sudoedit "$dir/wifi.nmconnection"
  if sudo grep -qE 'YOUR-WIFI-(NAME|PASSWORD)' "$dir/wifi.nmconnection"; then
    echo "WARNING: the profile still has placeholders; the tablet won't join Wi-Fi." >&2
  fi
fi

sync
say "Done. Move the card to the tablet and boot it."
