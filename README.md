# Pyrite

**A console-oriented gaming operating system for Linux, built on CachyOS and Arch Linux.**

Pyrite boots straight into a controller-driven console: OpenGamepadUI runs
inside Gamescope, and the games are launched from it. There is no desktop in
the way and no Big Picture Mode — the Steam library, the downloads and the
installs are handled by the Steam extension of OpenGamepadUI, the Lutris
extension brings in the games of Lutris (Epic, GOG, Amazon), and the FlatHub
extension adds the Flathub store.

The image also installs itself: the first thing it shows is a setup wizard
that asks whether the system should be written to a drive or simply tried out.

```
  +------------------------------------------------------------+
  |                                                            |
  |    Pyrite - a console oriented gaming system               |
  |    built on CachyOS and Arch Linux                         |
  |                                                            |
  +------------------------------------------------------------+

    1)  Install Pyrite to a drive
    2)  Try the system without installing
    3)  Open a shell

  Choice [2]:
```

## What is in the image

| Area | What it is |
|---|---|
| Kernel | `linux-cachyos` with the BORE scheduler, plus `linux-cachyos-bore` as an alternative |
| Performance | `gamemode`, `mangohud`, `ananicy-cpp` (process priorities), `auto-epp` (the AMD energy profile) |
| Frame generation | `mako-render` — the free (GPL-3.0) frame generation and spatial scaling layer, with the frame generation model included. It replaces the Lossless Scaling layer, which needs a paid licence |
| Windows games | `proton-ge-custom-bin`, `wine-staging`, `dxvk-bin`, `vkd3d-proton-bin`, `umu-launcher`, `steamcmd` |
| Storefronts | native `steam` client, `lutris`, `heroic-games-launcher-bin`, Flatpak and Flathub |
| Graphics | `vulkan-radeon`, `vulkan-intel`, `vulkan-swrast` (the software rasteriser, so the console also starts without a GPU driver) |
| Synchronisation | the `ntsync` module is loaded at boot for low-overhead Wine/Proton |
| Desktop | KDE Plasma inside Gamescope (the SteamOS-style desktop), Hyprland, plain Plasma |
| Installer | `pyrite-install`, a guided wizard around `archinstall`; `cachyos-calamares` is included as well |
| Bootloaders | `bios.syslinux` and `uefi.grub`; the image carries `/boot/grub/grub.cfg`, which is what Ventoy's GRUB2 mode looks for |

## Booting it

The image is a hybrid ISO: it boots on UEFI and on legacy BIOS, and it can be
dropped onto a Ventoy data partition.

* **Ventoy, normal mode** — copy the ISO onto the Ventoy partition and pick it
  in the menu. Ventoy hands the image over to its own boot loader.
* **Ventoy, GRUB2 mode** — press `r` in the Ventoy menu. The image carries a
  GRUB2 configuration in `/boot/grub/grub.cfg`, which is what that mode needs.
* **A plain USB stick** — write the ISO to the stick (Ventoy is not needed; the
  image boots on its own).
* **A VM** — attach the ISO as a CD-ROM. The image looks for the medium by its
  volume label `PYRITE`, which works for a CD-ROM, for a partition and for a
  loop device alike.

The serial console works as well: the kernel command line carries
`console=tty0 console=ttyS0,115200n8`.

## The console session

The greeter logs `gamer` into the console automatically. The session is a
Gamescope instance that runs OpenGamepadUI, and the games are launched from
it. To get to the desktop for maintenance, log out at the greeter and select
**Plasma (Gamescope)**.

## Frame generation

MAKO provides frame generation and spatial scaling. The layer is present for
every Vulkan application, but it only acts on the games that are started
through `mako-launch`:

```bash
# a game from the command line
mako-launch /path/to/the/game

# a Steam game: add this as the launch option
mako-launch %command%
```

The configuration interface is `mako-ui` (also on the desktop as *MAKO — Frame
Generation*). The frame generation model is installed with the package, so no
extra download is needed.

## Installing to disk

From the live image, the setup wizard offers it directly (choice 1). From a
running system:

```bash
sudo pyrite-install
```

The wizard asks for the hostname, the user account, the timezone, the keyboard
layout, the bootloader, the filesystem and the target disk, and then drives
`archinstall` in unattended mode. The installed system:

* uses the same package set as the image,
* keeps the CachyOS repositories (and prefers the **x86-64-v3** builds when the
  CPU supports AVX2),
* boots into the OpenGamepadUI console with the same tuning, the same `ntsync`
  setting and the same controller permissions,
* runs `pyrite-firstboot` once, which checks ntsync, enables gamemode, reports
  the graphics adapters and installs the OpenGamepadUI extensions.

`archinstall` and `cachyos-calamares` are both in the image, so the system can
also be installed with the graphical installer.

## Source

The profile, the build script and the packaging live in this repository:
<https://github.com/algochad/pyrite>.

## Building the image

The build is a shell script. It prepares everything the image needs and then
calls `mkarchiso`.

```bash
sudo ./build-setup.sh                 # everything: the local repository and the ISO
sudo ./build-setup.sh --deps-only     # only the build dependencies
sudo ./build-setup.sh --no-iso        # the local repository, but no ISO
sudo ./build-setup.sh --rebuild-image # rebuild the root file system image and the ISO
```

The script

1. checks the build host,
2. imports the CachyOS signing key into the pacman keyring,
3. builds the packages that are not in any binary repository (the OpenGamepadUI
   release, the Steam, Lutris and FlatHub extensions, the Proton-GE release,
   the MAKO frame generation layer, DXVK, VKD3D, Heroic, umu-launcher and
   SteamCMD) into the local offline repository `localrepo/`, signs them and
   adds them to the repository database,
4. writes the absolute path of that repository into the `pacman.conf` of the
   profile,
5. builds the image with `mkarchiso`.

The packages that are built from source are in `aur/`, one directory per
package, each with its `PKGBUILD`.

The image is written to `out/`.

### The layout of the repository

```
.
├── build-setup.sh            the build script
├── profile/                  the archiso profile
│   ├── profiledef.sh         what the image is called, how it is booted
│   ├── packages.x86_64       the package list
│   ├── pacman.conf           the repositories of the image and of the install
│   ├── airootfs/             the files of the live and the installed system
│   ├── syslinux/             the BIOS boot loader
│   ├── grub/                 the GRUB2 configuration (Ventoy's GRUB2 mode)
│   └── efiboot/              the EFI boot loader
├── aur/                      the packages that are built from source
├── localrepo/                the offline repository (created by the build)
└── out/                      the image (created by the build)
```

## Notes on the build

* The image is large: the package set installs to roughly 16 GiB, and the
  image itself is about 6 GiB.
* The root file system is compressed with zstd instead of xz: xz needs hours to
  compress that on a single core, while zstd needs minutes and gives a root
  file system that boots noticeably faster.
* The kernel parameters of the image are deliberately minimal. The archiso
  hook mounts the medium and the root file system by itself.
* The initramfs is built twice: once by the installation of the kernel, and
  once by `root/customize_airootfs.sh`, because the configuration of the image
  is only in place after the packages have been installed.
* The live environment keeps its state in RAM; the installed system does not.
* The `pyrite-live-setup.service` unit runs the setup wizard. It only runs in
  the live environment, and it holds the display manager back until the wizard
  is finished.

## Licence

The profile, the build script and the packaging in this repository are
released under the MIT licence. The packages that are built from source keep
their own licences.
