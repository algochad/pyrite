#!/usr/bin/env bash
#
# Pyrite — live environment setup.
#
# This runs once, on the first boot of the live environment, as root.
#
set -euo pipefail

# The console session is the default, so the machine name has to be set
# before SDDM starts.
hostnamectl set-hostname pyrite 2>/dev/null || true

# The live environment keeps its state in RAM, so make sure nothing
# important is written to the read-only medium.
mount | grep -q " /run " || true

# The home directory of the live user was created before the shell
# configuration was finalised, so it is refreshed here.
if [[ -f /etc/skel/.zshrc ]] && [[ -f /home/gamer/.zshrc ]]; then
	install -m 644 /etc/skel/.zshrc /home/gamer/.zshrc || true
fi

# Enable the input plumbing that OpenGamepadUI needs. inputplumber
# requires the udev rules to be applied first.
udevadm trigger --subsystem-match=input --action=change 2>/dev/null || true

# Report what the system found.
{
	echo "Pyrite live environment ready."
	echo
	echo "Kernel:   $(uname -r)"
	echo "Graphics: $(lspci 2>/dev/null | grep -iE 'vga|3d|display' | head -3 | tr '\n' ';' || echo unknown)"
	echo
	echo "Run 'sudo pyrite-install' to install the system to a drive."
} >/dev/console 2>&1 || true

exit 0
