#!/usr/bin/env python3
"""
Pre-flight check: find the files that more than one package of the
install set claims.

pacman only reports these once it has already unpacked half of the
packages, which makes every conflict cost a full build cycle. This reads
the file lists of every repository database and reports the paths that
two or more of the packages which are going to be installed claim.

pacman 7 keeps the file lists in a separate ".files" database, keyed
by "<name>-<version>"; the package name comes from the matching
description in the ".db" database.

Usage: conflict-check.py <pacman.conf> <package list file> [local repo]
"""

import os
import subprocess
import sys
import tarfile
from collections import defaultdict

LOCAL_REPO = "/build/localrepo"


def repo_packages(config):
    out = subprocess.run(
        ["pacman", "-Sl", "--config", config],
        capture_output=True, text=True, check=False,
    ).stdout
    result = {}
    for line in out.splitlines():
        parts = line.split()
        if len(parts) >= 2:
            result[parts[1]] = parts[0]
    return result


def db_names(dbpath):
    """Return {directory name: package name} for a description database."""
    names = {}
    try:
        with tarfile.open(dbpath, "r:*") as tar:
            for member in tar.getmembers():
                if not member.name.endswith("/desc"):
                    continue
                handle = tar.extractfile(member)
                if handle is None:
                    continue
                lines = handle.read().decode("utf-8", "replace").splitlines()
                name = None
                for index, line in enumerate(lines):
                    if line == "%NAME%":
                        name = lines[index + 1].strip()
                        break
                if name:
                    names[member.name.split("/")[0]] = name
    except (tarfile.TarError, OSError):
        pass
    return names


def db_files(dbpath):
    """Return {directory name: [paths]} for a ".files" database."""
    files = {}
    try:
        with tarfile.open(dbpath, "r:*") as tar:
            for member in tar.getmembers():
                if not member.name.endswith("/files"):
                    continue
                handle = tar.extractfile(member)
                if handle is None:
                    continue
                lines = handle.read().decode("utf-8", "replace").splitlines()
                listed = [
                    "/" + line.strip() for line in lines
                    if line.strip() and not line.startswith("%")
                ]
                files[member.name.split("/")[0]] = listed
    except (tarfile.TarError, OSError):
        pass
    return files


def main():
    if len(sys.argv) not in (3, 4):
        print(__doc__)
        return 2

    config, package_file = sys.argv[1], sys.argv[2]
    if len(sys.argv) == 4:
        globals()["LOCAL_REPO"] = sys.argv[3]

    with open(package_file, encoding="utf-8") as handle:
        wanted = {line.split("#")[0].strip() for line in handle}
    wanted.discard("")

    repos = repo_packages(config)
    sync_dir = "/var/lib/pacman/sync"

    owner = defaultdict(list)

    # The repository order decides which repository a package is taken
    # from, so the file list of that repository is the one that counts.
    repo_order = subprocess.run(
        ["pacman-conf", "--config", config, "--repo-list"],
        capture_output=True, text=True, check=False,
    ).stdout.split()

    # Map every package to the repository it comes from.
    origin = {}
    for repo in repo_order:
        for candidate in (f"{sync_dir}/{repo}.db", f"{LOCAL_REPO}/{repo}.db"):
            if not os.path.exists(candidate):
                continue
            for name in db_names(candidate).values():
                if name not in origin:
                    origin[name] = repo
            break

    for repo in repo_order:
        files_db = f"{sync_dir}/{repo}.files"
        local_files = f"{LOCAL_REPO}/{repo}.files"

        names = {}
        for candidate in (f"{sync_dir}/{repo}.db", f"{LOCAL_REPO}/{repo}.db"):
            if os.path.exists(candidate):
                names.update(db_names(candidate))
                break

        paths = {}
        for candidate in (files_db, local_files):
            if os.path.exists(candidate):
                paths.update(db_files(candidate))
                break

        for directory, listed in paths.items():
            package = names.get(directory)
            if package is None:
                package = directory
                for candidate in wanted:
                    if directory == candidate or directory.startswith(candidate + "-"):
                        package = candidate
                        break
            if package not in wanted:
                continue
            # Only the repository the package is actually taken from
            # contributes its file list.
            if origin.get(package, repo) != repo:
                continue
            for path in listed:
                owner[path].append(package)

    # Directories are shared by many packages and are not a conflict;
    # pacman creates them once.
    candidates = {
        p: v for p, v in owner.items()
        if len(set(v)) > 1 and not p.endswith("/")
    }

    # pacman allows two packages to own the same path when the contents
    # are identical (or one of them is a symlink to the same target).
    # The files are compared in the package cache, the same way pacman
    # compares them on disk.
    cache = "/var/cache/pacman/pkg"
    digests = {}

    # Index the package cache once, so that the archive of a package is
    # found without a scan of the whole directory.
    archives = {}
    if os.path.isdir(cache):
        wanted_sorted = sorted(wanted, key=len, reverse=True)
        for candidate in os.listdir(cache):
            if ".pkg.tar" not in candidate:
                continue
            # "name-version-repkg.pkg.tar.zst"; the name may itself
            # contain dashes and an epoch.
            for package in wanted_sorted:
                if candidate.startswith(package + "-"):
                    archives.setdefault(package, os.path.join(cache, candidate))
                    break

    def digest_of(package):
        """Return the sha256 of a path inside the cached package."""
        if package in digests:
            return digests[package]
        digests[package] = None
        archive = archives.get(package)
        if archive is None:
            return None
        try:
            with tarfile.open(archive, "r:*") as tar:
                for member in tar.getmembers():
                    if member.name.lstrip("./") == path.lstrip("/"):
                        handle = tar.extractfile(member)
                        if handle is not None:
                            import hashlib
                            digests[package] = hashlib.sha256(handle.read()).hexdigest()
                        break
        except (tarfile.TarError, OSError):
            pass
        return digests[package]

    conflicts = {}
    for path, packages in candidates.items():
        distinct = sorted(set(packages))
        contents = set()
        for package in distinct:
            contents.add(digest_of(package))
        if len(contents) == 1 and None not in contents:
            # Every package ships the same content for this path.
            continue
        conflicts[path] = distinct

    if not conflicts:
        print("No file conflicts found.")
        return 0

    print(f"{len(conflicts)} conflicting path(s):")
    for path, packages in sorted(conflicts.items()):
        print(f"  {path}")
        for package in sorted(set(packages)):
            print(f"      {package}")
    return 1


if __name__ == "__main__":
    sys.exit(main())
