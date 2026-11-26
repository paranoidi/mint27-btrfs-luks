# mint27-btrfs-luks

Installs Linux Mint 27 onto a whole disk with full-disk encryption:

| part | size | content |
|---|---|---|
| p1 | 512 MiB | ESP, vfat → `/boot/efi` |
| p2 | 4 GiB | ext4 → `/boot` |
| p3 | rest | LUKS2 → LVM VG `system` → LV `swap` (32G) + LV `root` (btrfs, `@` → `/`, `@home` → `/home`) |

Mint 27's installer can't build this layout and has no "Something else"
option, so the script uses `live-installer-expert-mode`: it prepares and mounts
everything under `/target`, starts the installer, and writes `fstab` and
`crypttab` when the installer pauses. It stops between steps to tell you what
to click.

## Use

1. Bake the script into the ISO (needs `xorriso`, no root):

   ```
   ./mint27-btrfs-luks.sh patch linuxmint-27-cinnamon-64bit.iso
   ```

   This writes `linuxmint-27-cinnamon-64bit-patched.iso`. Its boot setup is
   kept unchanged.

2. Boot the patched ISO, open a terminal, and run:

   ```
   sudo bash /cdrom/mint27-btrfs-luks.sh /dev/sdX
   ```

   **The whole disk is erased.** It shows `fdisk -l` and asks you to type
   `ERASE` first. `-h` lists the steps.

`/cdrom` is where Ubuntu-based live systems normally mount the boot medium.
If the script isn't there, `findmnt -o TARGET,SOURCE,FSTYPE | grep -i iso9660`
shows where the ISO is mounted.

Layout sizes and the VG name are constants at the top of the script.
