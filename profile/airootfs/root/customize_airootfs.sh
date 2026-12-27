#!/usr/bin/env bash
#
# Pyrite - customization of the live root file system.
#
# mkarchiso installs the packages into the root file system before
# this script runs, and the installation of the kernel builds its
# initramfs. At that moment the configuration of the initramfs of
# this image is not in place yet - the packages of the image overwrite
# it - so the initramfs would be built without the hooks that find
# the medium and mount the root file system.
#
# The initramfs is therefore built again here, with the configuration
# of this image.
#
set -eux

# The kernel images are taken out of the package directories: the
# boot directory of the root file system may have been cleaned up
# already, and mkinitcpio insists on a readable kernel image.
for kernel in linux-cachyos linux-cachyos-bore; do
	vmlinuz="$(pacman -Ql "${kernel}" | awk '/\/vmlinuz$/ {print $2}')"
	install -Dm644 "${vmlinuz}" "/boot/vmlinuz-${kernel}"
	mkinitcpio -p "${kernel}"
done
