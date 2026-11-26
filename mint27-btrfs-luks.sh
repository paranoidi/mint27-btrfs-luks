#!/usr/bin/env bash
# DESTRUCTIVE — wipes a whole disk and installs Linux Mint onto it with
# LUKS + LVM + btrfs, through live-installer-expert-mode (Mint 27's installer
# has no "Something else"). Run from the live stick; -h for the steps.
# `patch <iso>` (on any Linux box with xorriso, no sudo) bakes this script into a copy of the
# ISO, so the live session finds it at /cdrom/mint27-btrfs-luks.sh.
set -euo pipefail

VG=system
SWAP=32G
LOG=/tmp/live-installer-expert-mode.log

usage() {
    cat <<USAGE
usage: sudo bash $0 /dev/<whole disk>     in the live session
       bash $0 patch <mint.iso>          adds this script to <mint>-patched.iso
                                         (live session: /cdrom/mint27-btrfs-luks.sh)

Wipes the disk and walks through a Mint install, pausing for the clicks
only you can make in the installer. Layout:

  p1  512 MiB  ESP, vfat              -> /boot/efi
  p2  4 GiB    ext4                   -> /boot
  p3  rest     LUKS2 -> VG $VG -> LV swap (asked, default $SWAP, 0 = none) + LV root (btrfs @ -> /, @home -> /home)

Steps:
  1/3 Prepare disk: partition, encrypt, build LVM + btrfs, mount under /target
  2/3 Run installer: you click through to "Installation paused"
  3/3 Write fstab + crypttab: then you let the installer finish and reboot
USAGE
}
[[ ${1:-} == -h || ${1:-} == --help ]] && { usage; exit 0; }

if [[ ${1:-} == patch ]]; then
    (( $# == 2 )) || { usage >&2; exit 1; }
    iso=$2
    [[ -f $iso && $iso == *.iso ]] || { echo "$iso: not an .iso file" >&2; exit 1; }
    command -v xorriso >/dev/null || { echo "xorriso not installed (apt install xorriso)" >&2; exit 1; }
    out=${iso%.iso}-patched.iso
    rm -f "$out"
    # replay: keep the original BIOS/EFI boot setup exactly as it was.
    xorriso -indev "$iso" -outdev "$out" \
        -map "$(readlink -f "${BASH_SOURCE[0]}")" /mint27-btrfs-luks.sh \
        -boot_image any replay
    # Verify: the copy inside the ISO is byte-identical to this script.
    tmp=$(mktemp)
    xorriso -osirrox on -indev "$out" -extract /mint27-btrfs-luks.sh "$tmp" 2>/dev/null
    cmp -s "$tmp" "${BASH_SOURCE[0]}" || { rm -f "$tmp"; echo "verify FAILED: script in $out differs" >&2; exit 1; }
    rm -f "$tmp"
    cat <<NEXT

Wrote $out
(the script inside it was read back and matches this one).

Next:
  1. Put the patched ISO on a USB stick (copy it to a Ventoy stick, or write it
     with your usual tool) and boot the target machine from it.
  2. In the live session open a terminal and find the disk to install onto:
       lsblk -d -o NAME,SIZE,MODEL
  3. Run (the whole disk will be ERASED, after showing fdisk -l and asking):
       sudo bash /cdrom/mint27-btrfs-luks.sh /dev/sdX
     It walks you through the installer, pausing for the clicks you must make.
     -h shows the layout and the steps first.

If the file isn't at /cdrom, find where the ISO is mounted with:
  findmnt -o TARGET,SOURCE,FSTYPE | grep -i iso9660
NEXT
    exit 0
fi
(( $# == 1 )) || { usage >&2; exit 1; }
[[ $(id -u) == 0 ]] || { echo "run with sudo" >&2; exit 1; }

STEP=checks
die() { echo "[$STEP] $* — ABORT" >&2; exit 1; }
run() { printf '\n+ %s\n' "$*"; "$@"; }
banner() { STEP=$1; printf '\n\033[1m=== %s\033[0m\n' "$1"; }
# Read until the user types $1; q aborts.
confirm() {
    local a
    while :; do
        read -rp "Type $1 to continue (q aborts): " a
        [[ $a == "$1" ]] && return
        [[ $a == q ]] && die "aborted by user"
    done
}
installer_running() { pgrep -f live-installer >/dev/null; }

DISK=$1
for c in sfdisk wipefs mkfs.vfat mkfs.ext4 cryptsetup lvm mkfs.btrfs btrfs live-installer-expert-mode; do
    command -v "$c" >/dev/null || die "$c not found (run this from the Mint live stick)"
done
[[ -n ${DISPLAY:-} ]] || die "no DISPLAY — run from a terminal in the live desktop"
[[ -b $DISK && $(lsblk -dno TYPE "$DISK") == disk ]] || die "$DISK is not a whole disk"
[[ -z $(lsblk -no MOUNTPOINTS "$DISK" | tr -d '[:space:]') ]] || die "something on $DISK is mounted or active swap"
vgs "$VG" &>/dev/null && die "VG $VG already exists (earlier attempt still open? vgchange -an $VG; cryptsetup close <luks-…>)"
mountpoint -q /target && die "/target is already mounted"
installer_running && die "an installer is already running — close it first"

parts() { lsblk -lnpo NAME,TYPE "$DISK" | awk '$2 == "part" {print $1}'; }

# Mounts the target tree under /target, skipping anything already mounted.
mount_tree() {
    local spec
    for spec in "subvol=@ /dev/$VG/root /target" "subvol=@home /dev/$VG/root /target/home" \
                "defaults ${P[1]} /target/boot" "umask=0077 ${P[0]} /target/boot/efi"; do
        set -- $spec
        mountpoint -q "$3" && continue
        mkdir -p "$3"
        run mount -o "$1" "$2" "$3"
    done
}

# --- Step 1/3: prepare disk ------------------------------------------------------
banner "Step 1/3: Prepare disk"
fdisk -l "$DISK"
echo
# ponytail: only checks swap leaves >1 GiB for root; pick a sane size yourself.
while :; do
    read -rp "Swap size, e.g. 16G or 512M, 0 for none [$SWAP]: " s
    s=${s:-$SWAP}; s=${s^^}
    [[ $s =~ ^(0|[1-9][0-9]*[MGT])$ ]] || { echo "use 0 or a number with M, G or T"; continue; }
    (( $(numfmt --from=iec "$s") + (4 * 1024 + 512 + 1024) * 1024 * 1024 < $(lsblk -bdno SIZE "$DISK") )) \
        || { echo "$s doesn't fit on $DISK"; continue; }
    SWAP=$s; break
done
read -rp "Type ERASE to wipe $DISK (swap $SWAP): " answer
[[ $answer == ERASE ]] || { echo "aborted"; exit 1; }

for p in $(parts); do run wipefs -a "$p"; done
run wipefs -a "$DISK"
sfdisk "$DISK" <<'LAYOUT'
label: gpt
size=512MiB, type=U, name="EFI System Partition"
size=4GiB, type=L, name="boot"
type=L, name="luks"
LAYOUT
udevadm settle
mapfile -t P < <(parts)
(( ${#P[@]} == 3 )) || die "expected 3 partitions, got: ${P[*]}"
(( $(lsblk -bdno SIZE "${P[1]}") == 4294967296 )) || die "${P[1]} is not 4 GiB"

run mkfs.vfat -F32 "${P[0]}"
run mkfs.ext4 -F "${P[1]}"

run cryptsetup luksFormat --type luks2 "${P[2]}"
UUID=$(cryptsetup luksUUID "${P[2]}")
LUKS=luks-$UUID
run cryptsetup open "${P[2]}" "$LUKS"

run pvcreate "/dev/mapper/$LUKS"
run vgcreate "$VG" "/dev/mapper/$LUKS"
[[ $SWAP == 0 ]] || run lvcreate -L "$SWAP" -n swap "$VG"
run lvcreate -l 100%FREE -n root "$VG"
[[ $SWAP == 0 ]] || run mkswap "/dev/$VG/swap"
run mkfs.btrfs -f "/dev/$VG/root"

mnt=$(mktemp -d)
mount "/dev/$VG/root" "$mnt"
btrfs subvolume create "$mnt/@"
btrfs subvolume create "$mnt/@home"
umount "$mnt"; rmdir "$mnt"

mount_tree
for m in /target /target/home /target/boot /target/boot/efi; do
    mountpoint -q "$m" || die "$m not mounted"
done
findmnt -R /target

# --- Step 2/3: run installer -----------------------------------------------------
banner "Step 2/3: Run installer"
setsid live-installer-expert-mode >"$LOG" 2>&1 &
sleep 5
installer_running || { cat "$LOG" >&2; die "installer did not start (log above)"; }
cat <<TODO

The installer is open. In it:
  - go through language/timezone/keyboard/user as usual
  - Installation Type: Manual partitioning, then the "Expert mode" button
  - Home encryption: off (the whole disk is already encrypted)
  - Bootloader: $DISK (whole disk, no partition number)
  - Install, and wait for the "Installation paused" dialog. Don't close it.
TODO
while :; do
    confirm paused
    if [[ -x /target/usr/bin/apt-get && -d /target/etc ]]; then break; fi
    echo "/target doesn't hold a copied system yet — wait for \"Installation paused\"."
done

# --- Step 3/3: write fstab + crypttab --------------------------------------------
banner "Step 3/3: Write fstab + crypttab"
[[ -e /target/etc/fstab ]] && cp /target/etc/fstab /target/etc/fstab.orig
cat >/target/etc/fstab <<FSTAB
# <file system> <mount point>   <type>  <options>       <dump>  <pass>
/dev/mapper/$VG-root /               btrfs   defaults,subvol=@ 0       1
UUID=$(blkid -s UUID -o value "${P[1]}") /boot           ext4    defaults        0       2
UUID=$(blkid -s UUID -o value "${P[0]}")  /boot/efi       vfat    umask=0077      0       1
/dev/mapper/$VG-root /home           btrfs   defaults,subvol=@home 0       2
FSTAB
[[ $SWAP == 0 ]] || echo "/dev/mapper/$VG-swap none            swap    sw              0       0" >>/target/etc/fstab
echo "$LUKS UUID=$UUID none luks,discard" >/target/etc/crypttab
cat /target/etc/fstab; echo; cat /target/etc/crypttab
banner "Done"
cat <<DONE

Now in the installer: dismiss "Installation paused" (OK / Next) and let it
finish. When it asks to restart, say yes, and remove the stick. Expect: GRUB,
then a passphrase prompt for $LUKS, then the login screen.
DONE
