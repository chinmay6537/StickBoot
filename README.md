# StickBoot

A Mac app that makes bootable USB sticks for PCs, then checks that they start.

![StickBoot with a Windows 11 image](docs/windows.png)

**Status: early.** The write, read-back and boot-check code is tested on virtual disks. It hasn't been tested on a physical USB stick or a real PC yet. Back up anything important first.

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

You need Apple's Command Line Tools and a `Tools` folder with the helper programs: QEMU, wimlib, NTFS-3G, e2fsprogs, mtools, xz and zstd. The scripts in `Vendor` build the file system helpers. `Scripts/bundle_libs.py Tools` copies in any Homebrew libraries they need.

```bash
Scripts/build.sh
```

```bash
Scripts/test.sh
```

The tests use private files and virtual disks. They never open a USB drive.

## Credits and licence

GPL v3 or later. StickBoot builds on [Rufus](https://github.com/pbatard/rufus) by Pete Batard and contributors: its media layouts, boot records, Windows setup options and UEFI helpers. It's an independent app and isn't made or endorsed by the Rufus project. See [Credits](Resources/Credits.txt) for everything else it uses.
