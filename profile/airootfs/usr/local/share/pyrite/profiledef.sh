#!/usr/bin/env bash
# shellcheck disable=SC2034
#
# Pyrite — archiso profile definition
#
# Produces a hybrid ISO that boots on UEFI and on legacy BIOS, and that
# can be dropped onto a Ventoy data partition and booted from there.
#

iso_name="pyrite"
# The volume label is the name of the project. The boot loaders look
# for the medium by that label, and the initramfs mounts whatever
# device carries it, so the label has to be the same here, in the boot
# loaders and in the initramfs hook.
iso_label="PYRITE"
iso_publisher="Pyrite Project"
iso_application="Pyrite Live Gaming Console"
iso_version="$(date --date="@${SOURCE_DATE_EPOCH:-$(date +%s)}" +%Y.%m.%d)"

install_dir="arch"

# The boot modes of the image:
#
#   bios.syslinux  legacy BIOS via syslinux/isolinux. A BIOS (non-UEFI)
#                  machine cannot boot the ISO otherwise.
#   uefi.grub      UEFI via GRUB2, which installs a fallback
#                  EFI/BOOT/BOOTX64.EFI and places the configuration in
#                  /boot/grub/grub.cfg on the image.
#
# GRUB2 and not systemd-boot, because Ventoy looks for a GRUB2
# configuration in the image to boot it in its GRUB2 mode, and the two
# boot modes cannot be combined. The GRUB2 mode of Ventoy is the one
# that needs the image to carry the configuration; its normal mode
# boots the image through its own boot loader either way.
bootmodes=('bios.syslinux'
           'uefi.grub')

# pacman.conf of the profile; build-setup.sh rewrites the path of the
# local offline AUR repository in it before the build starts.
pacman_conf="pacman.conf"

airootfs_image_type="squashfs"
# zstd instead of xz: the image holds about 16 GiB of packages, and xz
# needs hours to compress that on a single core, while zstd needs
# minutes and gives a root filesystem that boots noticeably faster.
airootfs_image_tool_options=('-comp' 'zstd' '-Xcompression-level' '12')
bootstrap_tarball_compression=('zstd' '-c' '-T0' '--auto-threads=logical' '--long' '-19')

# The kernel parameters of the live environment. The archiso hook
# mounts the medium and the root file system by itself; a "root="
# parameter is not used here, and "quiet" would hide the message of
# the initramfs when it cannot find the medium.
kernel_params_x86_64="console=tty0 console=ttyS0,115200n8"
kernel_params_aarch64="console=tty0 console=ttyS0,115200n8"

#
# Ownership and permissions of files that the profile drops into the
# airootfs. mkarchiso copies the airootfs tree with
# "cp -a --no-preserve=ownership,mode", so every file that must not be
# world readable, or that must be owned by a specific user, has to be
# listed here.
#
file_permissions=(
  # --- credentials ---------------------------------------------------------
  ["/etc/shadow"]="0:0:400"
  ["/etc/gshadow"]="0:0:400"
  ["/etc/sudoers.d/gamer"]="0:0:440"

  # --- root's private directory -------------------------------------------
  ["/root"]="0:0:750"
  ["/root/.automated_script.sh"]="0:0:755"

  # --- session entry points ------------------------------------------------
  # The session wrappers are executed by the display manager on behalf of
  # the logged-in user; they must be executable and not writable by
  # anyone but root.
  ["/usr/local/bin/opengamepadui-session"]="0:0:755"
  ["/usr/local/bin/plasma-gamescope-session"]="0:0:755"

  # --- installation wizard and helper tooling -----------------------------
  ["/usr/local/bin/pyrite-install"]="0:0:755"
  ["/usr/local/bin/pyrite-live-setup"]="0:0:755"
  ["/usr/local/bin/pyrite-firstboot"]="0:0:755"
  ["/usr/local/bin/pyrite-session-switch"]="0:0:755"
  ["/usr/local/bin/pyrite-plugins"]="0:0:755"
  ["/usr/local/bin/pyrite-controller-setup"]="0:0:755"
  ["/usr/local/bin/pyrite-gpu-setup"]="0:0:755"
  ["/usr/local/bin/pyrite-v3"]="0:0:755"

  # --- OpenGamepadUI plugin store ----------------------------------------
  # The plugins are pre-installed system wide; they are read-only.
  ["/usr/local/share/pyrite/plugins"]="0:0:755"

  # --- runtime state of the live user -------------------------------------
  ["/home/gamer"]="1000:1000:750"

  # --- system configuration -----------------------------------------------
  ["/etc/sddm.conf.d/autologin.conf"]="0:0:644"
  ["/etc/sysctl.d/99-gaming.conf"]="0:0:644"
  ["/etc/modules-load.d/ntsync.conf"]="0:0:644"
  ["/etc/udev/rules.d/99-gaming-controllers.rules"]="0:0:644"
  ["/etc/udev/rules.d/98-gamemode.rules"]="0:0:644"
  ["/etc/gamemode.ini"]="0:0:644"
  ["/etc/systemd/system/auto-epp.service.d/pyrite.conf"]="0:0:644"
)
