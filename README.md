# StickBoot

A Mac app that makes bootable USB sticks for PCs, then checks that they start.

![StickBoot with a Windows 11 image](docs/windows.png)

**Status: early.** It hasn't been tested on a physical USB stick, a real PC or a full Windows ISO yet. On virtual disks, Alpine Linux starts to its login screen on UEFI and BIOS, FreeDOS and the UEFI Shell start, and the Windows stick layouts start a small test program. Back up anything important first.

## What it does

- **Starts the finished stick in a virtual PC** and shows you the screen, so you find out before you walk over to the PC. A pass can't guarantee every PC will start it.
- **Recognises the image.** Windows, Linux and disk images get sensible settings on their own.
- **Explains Secure Boot** before you write, and can use Windows's newer 2023 boot files when the ISO has them.
- **Writes several sticks in one go,** one after another, each with its own result.
- **Shows what's on a stick** before erasing it, and stops if the stick was swapped.
- **Windows setup options:** skip the hardware check, set up without a Microsoft account, create a local account, skip privacy questions, leave out extras.
- **Linux with saved changes,** FreeDOS, MS-DOS, empty sticks in eight formats, and backups to IMG, VHD, VHDX or FFU.
- **Downloads** Windows and UEFI Shell images, and carries on if the connection drops.
- **Finds fake sticks** by filling them completely and reading everything back.

Windows To Go, ReFS and FFU are experimental.

## Requirements

An Apple silicon Mac with macOS 27.

## Build

There's no ready-made app to download yet, and building takes some manual setup.

1. Install Apple's Command Line Tools.
2. Create a `Tools` folder and put these programs in it: `qemu-system-x86_64`, `qemu-img`, `wimlib-imagex`, `mkntfs`, `ntfscat`, `mke2fs`, `mtools`, `xz`, `zstd`, `ntree` and `syslinux-patch`. The last two come from the source in `Vendor`. The scripts there show the build commands used, but they expect the upstream source archives next to them, which aren't included.
3. Run `python3 Scripts/bundle_libs.py Tools` to copy in the Homebrew libraries they need.
4. Build the app, then run the tests:

```bash
Scripts/build.sh
```

```bash
Scripts/test.sh
```

The tests use private files and virtual disks. They never open a USB drive.

## Bundled boot files

`Resources` includes a few compiled boot files that StickBoot writes to sticks or uses in the virtual PC. Their source:

| Files | Source |
|---|---|
| `edk2-x86_64-code.fd`, `bios-256k.bin`, `vgabios-stdvga.bin`, `kvmvapic.bin`, `linuxboot_dma.bin` | [QEMU 11.2.0](https://download.qemu.org/qemu-11.2.0.tar.xz), which includes EDK II and SeaBIOS |
| `uefi-ntfs.img` | [UEFI:NTFS](https://github.com/pbatard/uefi-ntfs) |
| `bootx64.efi`, `bootaa64.efi`, `bootia32.efi` | [uefi-md5sum](https://github.com/pbatard/uefi-md5sum) |
| `br_*.bin`, `mbr_syslinux.bin`, `ldlinux_*`, `boot.img`, `core.img` | [Rufus](https://github.com/pbatard/rufus/tree/067e3d382aac96a122e6d7890faea751a982d010), from ms-sys, Syslinux and GRUB 2 |
| `COMMAND.COM`, `KERNEL.SYS` | [FreeDOS 1.4](https://www.ibiblio.org/pub/micro/pc-stuff/freedos/files/distributions/1.4/) |

## Credits and licence

GPL v3 or later. StickBoot builds on [Rufus](https://github.com/pbatard/rufus) by Pete Batard and contributors: its media layouts, boot records, Windows setup options and UEFI helpers. It's an independent app and isn't made or endorsed by the Rufus project. See [Credits](Resources/Credits.txt) for everything else it uses.
