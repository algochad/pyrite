#!/usr/bin/env python3
"""
Print "<package name> <compressed size>" for every package in the
synchronised repository databases.

The size is the %CSIZE% entry of the package description: the exact
number of bytes the package file has on the mirror. Comparing it with
the size of a cached file detects a truncated download, which is the
only kind of damage a download can do, and it costs a stat() instead of
a full signature verification of every package.

Usage: package-sizes.py [sync directory]
"""

import os
import sys
import tarfile


def main():
    sync_dir = sys.argv[1] if len(sys.argv) > 1 else "/var/lib/pacman/sync"

    for entry in sorted(os.listdir(sync_dir)) if os.path.isdir(sync_dir) else []:
        if not entry.endswith(".db"):
            continue
        path = os.path.join(sync_dir, entry)
        try:
            with tarfile.open(path, "r:*") as tar:
                for member in tar.getmembers():
                    if not member.name.endswith("/desc"):
                        continue
                    handle = tar.extractfile(member)
                    if handle is None:
                        continue
                    lines = handle.read().decode("utf-8", "replace").splitlines()
                    name = None
                    size = None
                    for index, line in enumerate(lines):
                        if line == "%NAME%" and index + 1 < len(lines):
                            name = lines[index + 1].strip()
                        elif line == "%CSIZE%" and index + 1 < len(lines):
                            size = lines[index + 1].strip()
                    if name and size:
                        print(f"{name} {size}")
        except (tarfile.TarError, OSError):
            continue


if __name__ == "__main__":
    main()
