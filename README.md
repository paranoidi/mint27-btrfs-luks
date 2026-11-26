# mint27-btrfs-luks

Installs Linux Mint 27 onto a whole disk with full-disk encryption:

| part | size | content |
|---|---|---|
| p1 | 512 MiB | ESP, vfat → `/boot/efi` |
| p2 | 4 GiB | ext4 → `/boot` |
| p3 | rest | LUKS2 → LVM VG `system` → LV `swap` (size asked, Enter = 32G, 0 = no swap) + LV `root` (btrfs, `@` → `/`, `@home` → `/home`) |

Mint 27's installer can't build this layout and has no "Something else"
option, so the script uses `live-installer-expert-mode`: it prepares and mounts
everything under `/target`, starts the installer, and writes `fstab` and
`crypttab` when the installer pauses. It stops between steps to tell you what
to click.

**Disclaimer:**

Use at your own risk. Ideally have only devices connected you are comfortable erasing.

## Use

### Step 1: Get the script into the live session

Pick one:

- **Download it in the live session** (needs network). Boot the stock ISO,
  open a terminal, and run:

  ```
  wget -O /tmp/mint27-btrfs-luks.sh https://raw.githubusercontent.com/paranoidi/mint27-btrfs-luks/main/mint27-btrfs-luks.sh
  ```

  or

  ```
  curl -fLo /tmp/mint27-btrfs-luks.sh https://raw.githubusercontent.com/paranoidi/mint27-btrfs-luks/main/mint27-btrfs-luks.sh
  ```

- **Bake it into the ISO** (no network needed at install time). On any Linux
  box with `xorriso`, no root:

  ```
  ./mint27-btrfs-luks.sh patch linuxmint-27-cinnamon-64bit.iso
  ```

  This writes `linuxmint-27-cinnamon-64bit-patched.iso` with the boot setup
  unchanged. In the live session the script is at `/cdrom/mint27-btrfs-luks.sh`.
  If it isn't there, `findmnt -o TARGET,SOURCE,FSTYPE | grep -i iso9660` shows
  where the ISO is mounted.

- **Second USB stick:** copy the script onto any stick, plug it in after
  booting, and use it from where the file manager mounts it
  (`/media/mint/<label>/`). Make sure the target disk isn't that stick.

- **Ventoy:** copy the stock ISO and the script onto a Ventoy stick; the
  script sits on the Ventoy data partition. Some live systems can't mount
  that partition while booted from it; if so, use another option.

### Step 2: Find the target disk

```
lsblk -d -o NAME,SIZE,MODEL
```

### Step 3: Run it

```
sudo bash /tmp/mint27-btrfs-luks.sh /dev/sdX
```

(use `/cdrom/…` or `/media/mint/<label>/…` instead of `/tmp/…` if you got the
script that way).

**The whole disk is erased.** It shows `fdisk -l` and asks you to type
`ERASE` first. `-h` lists the steps. It then runs three steps, each under its
own heading, and pauses whenever you need to click something in the installer:

1. **Prepare disk:** partition, encrypt, build LVM + btrfs, mount under `/target`.
2. **Run installer:** click through to "Installation paused".
3. **Write fstab + crypttab:** then let the installer finish and reboot.

The swap default and the VG name are constants at the top of the script.
