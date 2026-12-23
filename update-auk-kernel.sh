#!/usr/bin/env bash
# Update only the kernel partition (kernel + device trees + boot initrd) of the
# running auk tablet over SSH. No card reflash: the tablet keeps its password,
# SSH host keys and Wi-Fi.
#
# Only valid when the build changed nothing but the kernel partition (e.g.
# device-tree fixes). For changes to the NixOS system itself, reflash the card
# or deploy the system some other way (e.g. colmena).
#
# Usage:  ./update-auk-kernel.sh [user@host] [build]
#   user@host  default vergilcw@auk.local
#   build      a kernel partition image (depthcharge `kpart` output), or a disk
#              image build that contains one; default ./result next to this script
# Run it in a normal terminal: it asks for the tablet's sudo password.
set -euo pipefail

HOST="${1:-vergilcw@auk.local}"
RESULT="${2:-$(dirname "$(readlink -f "$0")")/result}"

die() { printf '\n\033[1;31mERROR: %s\033[0m\n' "$*" >&2; exit 1; }

build=$(readlink -e "$RESULT") || die "no build at $RESULT"
if [ -f "$build" ]; then
  kpart=$build
else
  drv=$(nix-store -qd "$build") || die "$build is not a Nix build"
  kpart=$(nix-store -q --references "$drv" | grep -E -- '-kpart-.*\.drv$' | xargs -r nix-store -q --outputs)
fi
[ -f "$kpart" ] || die "kernel partition image not found for $RESULT"
# A packed depthcharge image starts with a signed keyblock. Anything else (e.g.
# a raw kernel Image) would be written fine and then not boot.
[ "$(head -c 8 "$kpart" | tr -d '\0')" = CHROMEOS ] || die "$kpart is not a depthcharge kernel partition image"
echo "Kernel partition image: $kpart ($(stat -Lc %s "$kpart") bytes)"

# Runs on the tablet, as root.
REMOTE=$(cat <<'EOF'
set -euo pipefail
img=$1
die() { printf '\nERROR: %s\n' "$*" >&2; exit 1; }
[ -f "$img" ] || die "$img not found"
root=$(findmnt -no SOURCE /)
pk=$(lsblk -no PKNAME "$root" 2>/dev/null || true)
[ -n "$pk" ] || die "cannot find the disk holding / ($root)"
disk=/dev/$pk
mapfile -t parts < <(lsblk -lnpo NAME,PARTTYPE "$disk" | awk 'tolower($2)=="fe3a2a5d-4f32-41a7-b725-accc3285a309" {print $1}')
[ "${#parts[@]}" = 1 ] || die "expected one ChromeOS kernel partition on $disk, found ${#parts[@]}"
part=${parts[0]}
label=$(lsblk -no PARTLABEL "$part")
[ "$label" = KERNEL-A ] || die "$part is labelled '$label', not KERNEL-A"
isz=$(stat -c %s "$img"); psz=$(blockdev --getsize64 "$part")
[ "$isz" -le "$psz" ] || die "image ($isz bytes) is larger than $part ($psz bytes)"
echo
echo "Root filesystem: $root (disk $disk)"
echo "Will write $img ($isz bytes) to $part ($label, $psz bytes)"
read -rp 'Type yes to write it: ' ok
[ "$ok" = yes ] || die "aborted, nothing written"
dd if="$img" of="$part" bs=1M conv=fsync status=progress
cmp -n "$isz" "$img" "$part" || die "verification failed: $part differs from $img"
echo "Written and verified."
rm -f "$img"
read -rp 'Reboot now? [y/N] ' r
if [ "$r" = y ]; then systemctl reboot; fi
EOF
)

# Per-run upload directory, removed on every exit path. (After a reboot the
# tablet is unreachable, but by then the image is already gone.)
tmp=$(ssh "$HOST" mktemp -d) || die "cannot reach $HOST"
trap 'ssh -o ConnectTimeout=5 "$HOST" "rm -rf $tmp" 2>/dev/null || true' EXIT

scp "$kpart" "$HOST:$tmp/kpart.img"
# shellcheck disable=SC2029  # expanded locally on purpose
ssh -t "$HOST" "sudo bash -c $(printf '%q' "$REMOTE") _ $tmp/kpart.img"
