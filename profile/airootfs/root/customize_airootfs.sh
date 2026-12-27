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
# The files of an earlier version of the image are removed. They would
# otherwise run scripts that are not part of the image any more, and
# the wizard of the old version would take the console before the one
# of this version.
rm -f /etc/systemd/system/gamingos-*.service
rm -f /etc/systemd/system/multi-user.target.wants/gamingos-*.service
rm -f /usr/local/bin/gamingos-*
rm -f /etc/environment.d/99-gamingos.conf
rm -f /etc/profile.d/gamingos.sh
rm -f /etc/initcpio/hooks/gamingos /etc/initcpio/install/gamingos
rm -rf /usr/local/share/gamingos

# The drop-in configurations of the packages are removed: the one of
# this image is the only one that counts. The configuration of the
# archiso package asks for the network boot helpers, which are not
# part of the image, and mkinitcpio fails on them.
#
# The configuration of the image is kept in the share directory, so
# that it survives the removal and is put back in place here.
rm -f /etc/mkinitcpio.conf.d/*.conf
install -Dm644 /usr/local/share/pyrite/mkinitcpio.conf \
	/etc/mkinitcpio.conf.d/99-pyrite.conf

for kernel in linux-cachyos linux-cachyos-bore; do
	vmlinuz="$(pacman -Ql "${kernel}" | awk '/\/vmlinuz$/ {print $2}')"
	install -Dm644 "${vmlinuz}" "/boot/vmlinuz-${kernel}"
	mkinitcpio -p "${kernel}"
done
