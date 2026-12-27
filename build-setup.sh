#!/usr/bin/env bash
#
# Pyrite — build setup.
#
# Prepares everything that is needed to build the ISO:
#
#   1. verifies that the host can build an archiso image,
#   2. imports the CachyOS signing key so that the CachyOS repositories
#      can be verified,
#   3. builds the packages that are not in any binary repository from
#      their upstream sources (the AUR packages) into a local offline
#      repository,
#   4. points the profile's pacman.conf at that local repository,
#   5. runs mkarchiso.
#
# The script is idempotent: it can be re-run to rebuild the ISO.
#
# Usage:
#   ./build-setup.sh              build the ISO
#   ./build-setup.sh --deps-only  only install the build dependencies
#   ./build-setup.sh --no-iso     build the local repository, do not build
#                                 the ISO
#   ./build-setup.sh --rebuild-image
#                                 rebuild the root filesystem image and the
#                                 ISO from the existing installation, without
#                                 reinstalling the packages
#
set -euo pipefail

readonly SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
readonly PROFILE_DIR="${SCRIPT_DIR}/profile"
readonly AUR_DIR="${SCRIPT_DIR}/aur"
readonly LOCAL_REPO_DIR="${SCRIPT_DIR}/localrepo"
readonly WORK_DIR="${SCRIPT_DIR}/.work"

# The packages that are built from source and put into the local
# repository. Each one has a PKGBUILD in the aur/ directory.
readonly AUR_PACKAGES=(
	"opengamepadui-bin"
	"proton-ge-custom-bin"
	"mako-render"
	"dxvk-bin"
	"vkd3d-proton-bin"
	"heroic-games-launcher-bin"
	"umu-launcher-git"
	"steamcmd"
	"gamescope-session-plus-git"
	"opengamepadui-steam"
	"opengamepadui-lutris"
	"opengamepadui-flathub"
)

# The CachyOS signing key. It is distributed as a keyring package; the
# package is fetched directly and its key added to the pacman keyring.
readonly CACHYOS_KEYRING_PKG="cachyos-keyring-20240331-1-any.pkg.tar.zst"
readonly CACHYOS_KEYRING_URL="https://mirror.cachyos.org/repo/x86_64/cachyos/${CACHYOS_KEYRING_PKG}"
readonly CACHYOS_KEY_FINGERPRINT="882DCFE48E2051D48E2562ABF3B607488DB35A47"

log()  { printf '\033[1;36m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m!!\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31mxx\033[0m %s\n' "$*" >&2; exit 1; }

DO_DEPS_ONLY=0
DO_ISO=1
REBUILD_IMAGE=0
for arg in "$@"; do
	case "${arg}" in
		--deps-only) DO_DEPS_ONLY=1; DO_ISO=0 ;;
		--no-iso)    DO_ISO=0 ;;
		--rebuild-image) REBUILD_IMAGE=1 ;;
		--help|-h)
			sed -n '2,22p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
			exit 0
			;;
		*) die "Unknown option: ${arg}" ;;
	esac
done

# ---------------------------------------------------------------------------
# 1. Host requirements.
# ---------------------------------------------------------------------------
check_host() {
	log "Checking the build host."

	[[ $EUID -eq 0 ]] || die "The build must run as root (mkarchiso needs it)."

	command -v mkarchiso >/dev/null 2>&1 || die "archiso is not installed. Run: pacman -S archiso"
	command -v makepkg  >/dev/null 2>&1 || die "base-devel is not installed. Run: pacman -S base-devel"
	command -v bsdtar   >/dev/null 2>&1 || die "libarchive-tools is not installed. Run: pacman -S libarchive-tools"
	command -v git     >/dev/null 2>&1 || die "git is not installed. Run: pacman -S git"
	command -v grub-mkstandalone >/dev/null 2>&1 || die "grub is not installed. Run: pacman -S grub"

	[[ -f "${PROFILE_DIR}/profiledef.sh" ]] || die "profiledef.sh not found in ${PROFILE_DIR}"
	[[ -f "${PROFILE_DIR}/packages.x86_64" ]] || die "packages.x86_64 not found in ${PROFILE_DIR}"

	log "Host is ready."
}

# ---------------------------------------------------------------------------
# 2. The CachyOS keyring.
# ---------------------------------------------------------------------------
import_cachyos_keyring() {
	log "Importing the CachyOS signing key."

	if pacman-key --list-keys --with-colons 2>/dev/null \
		| awk -F: '/^fpr/{print $10}' \
		| grep -qi "${CACHYOS_KEY_FINGERPRINT}"; then
		log "The CachyOS key is already trusted."
		return 0
	fi

	local tmpdir="${WORK_DIR}/keyring"
	mkdir -p "${tmpdir}"

	if [[ ! -f "${tmpdir}/${CACHYOS_KEYRING_PKG}" ]]; then
		log "Downloading ${CACHYOS_KEYRING_PKG}..."
		curl -fsSL --max-time 180 -o "${tmpdir}/${CACHYOS_KEYRING_PKG}" "${CACHYOS_KEYRING_URL}" \
			|| die "Could not download the CachyOS keyring package."
	fi

	( cd "${tmpdir}" && bsdtar -xf "${CACHYOS_KEYRING_PKG}" ) || die "Could not extract the keyring package."

	install -d -m 0755 /usr/share/pacman/keyrings
	install -m 0644 "${tmpdir}/usr/share/pacman/keyrings/cachyos.gpg" /usr/share/pacman/keyrings/
	install -m 0644 "${tmpdir}/usr/share/pacman/keyrings/cachyos-trusted" /usr/share/pacman/keyrings/
	install -m 0644 "${tmpdir}/usr/share/pacman/keyrings/cachyos-revoked" /usr/share/pacman/keyrings/

	pacman-key --init >/dev/null 2>&1 || true
	pacman-key --populate archlinux >/dev/null 2>&1 || true
	pacman-key --add /usr/share/pacman/keyrings/cachyos.gpg >/dev/null
	pacman-key --lsign-key "${CACHYOS_KEY_FINGERPRINT}" >/dev/null

	pacman-key --list-keys "${CACHYOS_KEY_FINGERPRINT}" >/dev/null 2>&1 \
		|| die "The CachyOS key could not be trusted."

	log "The CachyOS key is trusted."
}

# ---------------------------------------------------------------------------
# 3. The local offline repository.
# ---------------------------------------------------------------------------

# The build dependencies of every package that is built here. They are
# installed up front as root, because makepkg itself refuses to run as
# root and its --syncdeps would need a working sudo setup.
readonly -A AUR_MAKEDEPENDS=(
	["opengamepadui-bin"]=""
	["proton-ge-custom-bin"]=""
	["mako-render"]=""
	["dxvk-bin"]=""
	["vkd3d-proton-bin"]=""
	["heroic-games-launcher-bin"]=""
	["umu-launcher-git"]="cargo git scdoc python-build python-installer python-hatchling python-maturin python-pip"
	["steamcmd"]=""
	["gamescope-session-plus-git"]=""
	["opengamepadui-steam"]=""
	["opengamepadui-lutris"]=""
	["opengamepadui-flathub"]=""
)

# makepkg refuses to run as root, so the packages are built by an
# unprivileged user. fakeroot provides the fake root that the package
# scripts need.
readonly BUILD_USER="pyrite-builder"

# The local repository is signed with a dedicated key. The packages
# themselves are built from upstream sources whose checksums are
# verified by makepkg, and signing them means that pacman can verify
# them too when they are installed into the image.
readonly SIGNING_KEY_UID="Pyrite Local Repository <pyrite@localhost>"
readonly SIGNING_KEY_HOME="/etc/pacman.d/gnupg"

ensure_signing_key() {
	local fingerprint

	fingerprint=$(gpg --homedir "${SIGNING_KEY_HOME}" --list-secret-keys --with-colons 2>/dev/null \
		| awk -F: '/^fpr/{print $10; exit}')

	if [[ -z "${fingerprint}" ]]; then
		log "Creating the local repository signing key."
		mkdir -p "${SIGNING_KEY_HOME}"
		chmod 0700 "${SIGNING_KEY_HOME}"
		gpg --homedir "${SIGNING_KEY_HOME}" --batch --passphrase '' \
			--quick-generate-key "${SIGNING_KEY_UID}" rsa4096 sign 2y >/dev/null 2>&1 \
			|| die "Could not create the local repository signing key."
		fingerprint=$(gpg --homedir "${SIGNING_KEY_HOME}" --list-secret-keys --with-colons 2>/dev/null \
			| awk -F: '/^fpr/{print $10; exit}')
	fi

	# The key has to be trusted, otherwise pacman rejects the packages
	# it signed.
	pacman-key --add "${SIGNING_KEY_HOME}/pubring.kbx" >/dev/null 2>&1 || true
	pacman-key --lsign-key "${fingerprint}" >/dev/null 2>&1 || true

	printf '%s' "${fingerprint}"
}

sign_local_packages() {
	log "Signing the packages of the local repository."

	local fingerprint
	fingerprint=$(ensure_signing_key)
	[[ -n "${fingerprint}" ]] || die "No signing key is available."

	local package
	local signed=0
	for package in "${LOCAL_REPO_DIR}"/*.pkg.tar.*; do
		[[ -f "${package}" ]] || continue
		[[ "${package}" == *.sig ]] && continue
		# The signature is always written again: a signature that was
		# left over from an earlier build of a package with the same
		# name does not match the package and makes pacman refuse it.
		rm -f "${package}.sig"
		gpg --homedir "${SIGNING_KEY_HOME}" --batch --yes \
			--pinentry-mode loopback --passphrase '' \
			--detach-sign --output "${package}.sig" "${package}" >/dev/null 2>&1 || {
			warn "Could not sign $(basename "${package}")"
			continue
		}
		signed=$((signed + 1))
	done

	log "Signed ${signed} package(s)."
}

ensure_build_user() {
	if id "${BUILD_USER}" >/dev/null 2>&1; then
		return 0
	fi
	log "Creating the unprivileged build user '${BUILD_USER}'."
	useradd --system --create-home --shell /usr/bin/bash "${BUILD_USER}"
}

install_makedepends() {
	local pkgname="$1"
	local deps="${AUR_MAKEDEPENDS[${pkgname}]:-}"
	[[ -n "${deps}" ]] || return 0

	log "${pkgname}: installing the build dependencies."
	# shellcheck disable=SC2086
	pacman -S --noconfirm --needed --asdeps ${deps} >/dev/null 		|| warn "${pkgname}: not all build dependencies could be installed."
}

build_aur_packages() {
	log "Building the packages that are not in any binary repository."

	mkdir -p "${LOCAL_REPO_DIR}"
	mkdir -p "${WORK_DIR}/aur"

	# A makepkg cache keeps the downloads between runs.
	mkdir -p "${WORK_DIR}/pkgcache"
	chmod 0777 "${WORK_DIR}" "${WORK_DIR}/pkgcache"

	ensure_build_user

	# makepkg.conf for the build: a shared source cache so that the
	# downloads survive a re-run, and a writable build directory.
	# Start from the stock configuration and override only what is
	# needed: a shared source cache so that downloads survive a re-run,
	# and a writable build directory for the unprivileged build user.
	cp -f /etc/makepkg.conf "${WORK_DIR}/makepkg.conf"
	local signing_fingerprint
	signing_fingerprint=$(ensure_signing_key)

	cat >> "${WORK_DIR}/makepkg.conf" <<EOF

# --- Pyrite build overrides ---
SRCDEST=${WORK_DIR}/pkgcache
BUILDDIR=${WORK_DIR}/build
BUILDUSER=${BUILD_USER}
GPGKEY=${signing_fingerprint}
EOF
	chmod 0777 "${WORK_DIR}" "${WORK_DIR}/pkgcache"
	mkdir -p "${WORK_DIR}/build"
	chmod 0777 "${WORK_DIR}/build"

	local pkgname
	local built=0
	local failed=()

	for pkgname in "${AUR_PACKAGES[@]}"; do
		local pkgdir="${AUR_DIR}/${pkgname}"

		if [[ ! -d "${pkgdir}" ]]; then
			warn "No PKGBUILD for ${pkgname}, skipping."
			failed+=("${pkgname}")
			continue
		fi

		# Already in the local repository?
		if compgen -G "${LOCAL_REPO_DIR}/${pkgname}-*.pkg.tar.*" >/dev/null; then
			log "${pkgname}: already built."
			continue
		fi

		install_makedepends "${pkgname}"

		# The build directory must belong to the build user.
		chown -R "${BUILD_USER}:${BUILD_USER}" "${pkgdir}"
		chmod 0755 "${pkgdir}"

		log "${pkgname}: building..."
		(
			cd "${pkgdir}" || exit 1
			# --noconfirm: unattended build.
			# --skippgpcheck: the sources are verified against the
			#   checksums in the PKGBUILD, and the makepkg signing key
			#   does not exist on a build host.
			# --nodeps: the dependencies are installed by this script.
			# --nocheck: the upstream check functions need a desktop
			#   session, which a build host does not have.
			# --cleanbuild: never reuse a dirty build directory.
			runuser -u "${BUILD_USER}" -- makepkg \
				--noconfirm \
				--skippgpcheck \
				--nodeps \
				--nocheck \
				--cleanbuild \
				--clean \
				--needed \
				--config "${WORK_DIR}/makepkg.conf" \
				--log \
				|| exit 1
		) >"${WORK_DIR}/aur/${pkgname}.build.log" 2>&1 || {
			warn "${pkgname}: the build failed. See ${WORK_DIR}/aur/${pkgname}.build.log"
			failed+=("${pkgname}")
			continue
		}

		# Collect the artifacts: the package and its detached
		# signature. The signature has to travel with the package, or
		# pacman refuses to install it.
		local artifacts
		mapfile -t artifacts < <(find "${pkgdir}" -maxdepth 1 -name '*.pkg.tar.*' ! -name '*.sig' -type f)
		if (( ${#artifacts[@]} == 0 )); then
			warn "${pkgname}: the build produced no package."
			failed+=("${pkgname}")
			continue
		fi
		cp -f "${artifacts[@]}" "${LOCAL_REPO_DIR}/"
		local signature
		for signature in "${artifacts[@]}"; do
			if [[ -f "${signature}.sig" ]]; then
				cp -f "${signature}.sig" "${LOCAL_REPO_DIR}/"
			else
				warn "${pkgname}: $(basename "${signature}") has no detached signature; signing it now."
				gpg --homedir "${SIGNING_KEY_HOME}" --batch --yes \
					--pinentry-mode loopback --passphrase '' \
					--detach-sign --output "${LOCAL_REPO_DIR}/$(basename "${signature}").sig" \
					"${LOCAL_REPO_DIR}/$(basename "${signature}")" >/dev/null 2>&1 || true
			fi
		done
		chown -R "${BUILD_USER}:${BUILD_USER}" "${pkgdir}" || true
		built=$((built + 1))
	done

	# The OpenGamepadUI extensions are not packages: they are the
	# prebuilt plugin archives from the official plugin registry. They
	# are copied into the ISO so that the console has them available
	# without a network connection.
	bundle_ogui_plugins

	# Sign the packages, so that pacman can verify them when they are
	# installed into the ISO.
	sign_local_packages

	log "Local repository: ${built} package(s) built."
	if (( ${#failed[@]} > 0 )); then
		warn "Could not build: ${failed[*]}"
		warn "The ISO will be built without those packages; remove the"
		warn "corresponding lines from packages.x86_64 or fix the build."
	fi

	# Regenerate the repository database. Only the packages themselves
	# are passed to repo-add: the detached signatures live next to them
	# and would be rejected as "not a package file".
	if command -v repo-add >/dev/null 2>&1; then
		local -a repo_packages=()
		mapfile -t repo_packages < <(find "${LOCAL_REPO_DIR}" -maxdepth 1 -type f -name '*.pkg.tar.*' ! -name '*.sig' | sort)
		if (( ${#repo_packages[@]} == 0 )); then
			warn "There are no packages for the local repository."
		else
			( cd "${LOCAL_REPO_DIR}" && repo-add --remove "${LOCAL_REPO_DIR}/pyrite-local.db.tar.gz" "${repo_packages[@]}" >/dev/null 2>&1 ) \
				&& log "Local repository database updated." \
				|| warn "Could not update the local repository database."
		fi
	else
		warn "repo-add is not available; the local repository has no database."
		warn "Install the 'pacman-contrib' package to build one."
	fi
}

# The OpenGamepadUI plugin archives, with their checksums from the
# official plugin registry.
bundle_ogui_plugins() {
	# The plugins are also shipped by the opengamepadui-{steam,lutris,
	# flathub} packages, which install them into
	# /usr/local/share/pyrite/plugins. They are bundled here under a
	# separate directory so that the two do not collide, and so that
	# the console still has the extensions when those packages could
	# not be built.
	local plugin_dir="${PROFILE_DIR}/airootfs/usr/local/share/pyrite/plugins-bundled"
	mkdir -p "${plugin_dir}"

	local -a entries=(
		"steam|https://github.com/ShadowBlip/OpenGamepadUI-steam/releases/download/v2.0.0/steam.zip|c51cab56449fdca2a393e6cb7c5d969a54b8a8005baec8f621e10cd653e5ebc4"
		"lutris|https://github.com/ShadowBlip/OpenGamepadUI-lutris/releases/download/v2.0.0/lutris.zip|4958bd2ac4ca8524afb695cfc72d994a9749545b5addf3aafa66f5d8646c9465"
		"flathub|https://github.com/ShadowBlip/OpenGamepadUI-flathub/releases/download/v2.0.0/flathub.zip|c14f54a1636d19dbcc8105309172084ecc5bebfbb44717deb9ac173270e90608"
	)

	local entry id url sha
	for entry in "${entries[@]}"; do
		id="${entry%%|*}"; entry="${entry#*|}"
		url="${entry%%|*}"; sha="${entry##*|}"

		local archive="${plugin_dir}/${id}.zip"
		if [[ -f "${archive}" ]] && [[ "$(sha256sum "${archive}" | awk '{print $1}')" == "${sha}" ]]; then
			continue
		fi

		log "Fetching the OpenGamepadUI ${id} extension..."
		curl -fsSL --max-time 300 -o "${archive}.tmp" "${url}" \
			|| { warn "Could not download the ${id} extension."; rm -f "${archive}.tmp"; continue; }

		if [[ "$(sha256sum "${archive}.tmp" | awk '{print $1}')" != "${sha}" ]]; then
			warn "Checksum mismatch for the ${id} extension."
			rm -f "${archive}.tmp"
			continue
		fi

		mv -f "${archive}.tmp" "${archive}"
	done
}

# ---------------------------------------------------------------------------
# 4. Point pacman.conf at the local repository.
# ---------------------------------------------------------------------------
configure_local_repo() {
	log "Pointing the profile's pacman.conf at the local repository."

	local conf="${PROFILE_DIR}/pacman.conf"
	[[ -f "${conf}" ]] || die "${conf} not found."

	# Replace the placeholder with the absolute path of the local
	# repository. A file:// URL is what pacman expects for a local
	# repository. The replacement is done with a small python snippet
	# so that it also works on a re-run, when the placeholder has
	# already been substituted.
	python3 - "${conf}" "${LOCAL_REPO_DIR}" <<'PY'
import re
import sys

path, repo = sys.argv[1], sys.argv[2]

with open(path, encoding="utf-8") as handle:
    text = handle.read()

# Replace the placeholder inside the [pyrite-local] section, or the
# existing file:// URL if the placeholder was already substituted. The
# section header is part of the match and is written back unchanged.
text = re.sub(
    r"(?m)^(\[pyrite-local\][ \t]*$\n[ \t]*Server[ \t]*=[ \t]*)\S+",
    lambda match: f"{match.group(1)}file://{repo}",
    text,
)

if "PYRITE_LOCAL_REPO_PLACEHOLDER" in text:
    text = text.replace(
        "Server = file:///PYRITE_LOCAL_REPO_PLACEHOLDER",
        f"Server = file://{repo}",
    )

with open(path, "w", encoding="utf-8") as handle:
    handle.write(text)
PY

	if grep -q "PYRITE_LOCAL_REPO_PLACEHOLDER" "${conf}"; then
		die "The local repository placeholder was not replaced in ${conf}."
	fi
	if ! grep -q "^Server = file://${LOCAL_REPO_DIR}$" "${conf}"; then
		die "The local repository path was not written to ${conf}."
	fi

	log "Local repository: file://${LOCAL_REPO_DIR}"
}

# ---------------------------------------------------------------------------
# 4b. Verify the package cache.
# ---------------------------------------------------------------------------

# The compressed size of every package, as recorded in the repository
# databases. Comparing it with the size of a cached file is the cheapest
# way to detect a truncated download.
declare -A PACKAGE_SIZES=()
declare -a PACKAGE_NAMES=()

load_package_sizes() {
	local helper="${PROFILE_DIR}/airootfs/usr/local/share/pyrite/package-sizes.py"
	[[ -f "${helper}" ]] || return 0

	local name size
	while read -r name size; do
		[[ -n "${name}" && -n "${size}" ]] || continue
		# The same package name can exist in more than one repository
		# with a different build, so several sizes are recorded.
		if [[ -n "${PACKAGE_SIZES[${name}]:-}" ]]; then
			PACKAGE_SIZES["${name}"]="${PACKAGE_SIZES[${name}]} ${size}"
		else
			PACKAGE_SIZES["${name}"]="${size}"
		fi
	done < <(python3 "${helper}" 2>/dev/null)

	# The package names, longest first, so that the longest match wins.
	mapfile -t PACKAGE_NAMES < <(grep -vE '^\s*(#|$)' "${PROFILE_DIR}/packages.x86_64" | awk '{print length, $0}' | sort -rn | cut -d' ' -f2-)
}

verify_package_cache() {
	local cache_dir
	cache_dir="$(pacman-conf CacheDir)"
	[[ -d "${cache_dir}" ]] || return 0

	local -a packages=()
	mapfile -t packages < <(find "${cache_dir}" -maxdepth 1 -type f -name '*.pkg.tar.*' ! -name '*.sig' 2>/dev/null)
	(( ${#packages[@]} > 0 )) || return 0

	log "Verifying ${#packages[@]} cached package(s)."
	load_package_sizes

	local package
	local broken=0
	for package in "${packages[@]}"; do
		# A package that was truncated by a network hiccup is the only
		# kind of damage a download can do, and it is detected by the
		# size: the repository database records the exact size of every
		# package, and pacman checks the signature afterwards anyway.
		# The file name carries the name, the version, the release and
		# the architecture; the package name is the longest of the
		# wanted names that the file name starts with.
		local file="${package##*/}"
		file="${file%.pkg.tar.*}"
		local name=""
		local candidate
		for candidate in "${PACKAGE_NAMES[@]}"; do
			if [[ "${file}" == "${candidate}-"* ]]; then
				name="${candidate}"
				break
			fi
		done
		local expected=""
		[[ -n "${name}" ]] && expected="${PACKAGE_SIZES[${name}]:-}"
		local actual=0
		[[ -f "${package}" ]] && actual=$(stat -c %s "${package}" 2>/dev/null || echo 0)
		if [[ -n "${expected}" ]]; then
			# The same package name can exist in more than one
			# repository, with a different build and therefore a
			# different size. The file is intact when its size
			# matches any of the known sizes.
			local matched=0 known
			for known in ${expected}; do
				[[ "${known}" == "${actual}" ]] && matched=1
			done
			if (( ! matched )); then
				warn "Removing the truncated cache entry $(basename "${package}") (${actual} bytes, expected one of: ${expected})"
				rm -f "${package}" "${package}.sig"
				broken=$((broken + 1))
				continue
			fi
		elif ! bsdtar -tf "${package}" >/dev/null 2>&1; then
			warn "Removing the unreadable cache entry $(basename "${package}")"
			rm -f "${package}" "${package}.sig"
			broken=$((broken + 1))
		fi
	done

	if (( broken > 0 )); then
		log "Removed ${broken} damaged package(s); they will be downloaded again."
	else
		log "The package cache is intact."
	fi
}

# ---------------------------------------------------------------------------
# 5. Copy the runtime files that the ISO and the installed system share.
# ---------------------------------------------------------------------------
stage_runtime_files() {
	log "Staging the shared runtime files."

	local share_dir="${PROFILE_DIR}/airootfs/usr/local/share/pyrite"
	mkdir -p "${share_dir}"

	# The installed system uses the same package list as the ISO.
	cp -f "${PROFILE_DIR}/packages.x86_64" "${share_dir}/packages.x86_64"

	# A version marker, so that a running system can tell which build it
	# came from.
	cp -f "${PROFILE_DIR}/profiledef.sh" "${share_dir}/profiledef.sh"

	log "Runtime files staged."
}

# ---------------------------------------------------------------------------
# 5b. Check for conflicting files.
#
# pacman only reports a conflict once it has already unpacked half of
# the packages, so every conflict costs a complete build cycle. The
# file lists of the repositories are read instead, which finds the same
# problems in seconds.
# ---------------------------------------------------------------------------
check_file_conflicts() {
	local checker="${PROFILE_DIR}/airootfs/usr/local/share/pyrite/conflict-check.py"
	[[ -f "${checker}" ]] || return 0

	log "Checking the package set for conflicting files."

	local report
	report="$(python3 "${checker}" "${PROFILE_DIR}/pacman.conf" "${PROFILE_DIR}/packages.x86_64" 2>&1)" || true

	if [[ "${report}" == *"conflicting path"* ]]; then
		printf '%s\n' "${report}" >&2
		die "The package set contains conflicting files. Fix the list and run the build again."
	fi

	log "No conflicting files."
}

# ---------------------------------------------------------------------------
# 6. Build the ISO.
# ---------------------------------------------------------------------------
build_iso() {
	log "Building the ISO with mkarchiso."

	# A package that was truncated by a network hiccup stays in the
	# cache and makes pacman refuse the whole transaction, because the
	# signature of a truncated file does not match. The cached packages
	# are therefore verified and the broken ones are removed, so that
	# they are downloaded again.
	verify_package_cache

	# The ISO is large; make sure there is room.
	local needed_mb=8192
	local avail_mb
	avail_mb=$(df -Pm "${SCRIPT_DIR}" | awk 'NR==2{print $4}')
	if (( avail_mb < needed_mb )); then
		warn "Only ${avail_mb} MiB free; the build may fail."
	fi

	# mkarchiso remembers which steps it has already done in marker
	# files in the work directory. When only the root filesystem changed,
	# the markers of the image and ISO steps are removed so that they
	# run again, while the packages stay installed.
	if (( REBUILD_IMAGE )); then
		log "Rebuilding the root filesystem image and the ISO."
		local work_dir="${PROFILE_DIR}/../work"
		work_dir="$(cd -- "${SCRIPT_DIR}" && pwd)/work"
		rm -f "${work_dir}"/base._prepare_airootfs_image \
			"${work_dir}"/base._mkairootfs_squashfs \
			"${work_dir}"/build._build_buildmode_iso \
			"${work_dir}"/iso._build_iso_image
	fi

	# The profile directory is a positional argument; -p selects extra
	# packages to install and -C the pacman configuration.
	# pacman asks which provider to use when a dependency can be
	# satisfied by several packages (the virtual "tessdata" provide is
	# implemented by 128 of them). --noconfirm does not answer that
	# menu, so the default is fed in on stdin: an endless stream of
	# empty lines, each of which selects the first entry.
	# The customize step runs a chroot, which mounts /proc, /sys and
	# /dev in the root file system. A mount that is left over is read
	# by mksquashfs while it builds the image - and /proc never ends,
	# so the compression would run forever. Everything under the work
	# directory is unmounted here.
	local work_dir
	work_dir="$(cd -- "${SCRIPT_DIR}" && pwd)/work"
	if command -v findmnt >/dev/null 2>&1; then
		while read -r mountpoint; do
			[[ -n "${mountpoint}" ]] || continue
			umount -R "${mountpoint}" 2>/dev/null || true
		done < <(findmnt -rn -o TARGET 2>/dev/null | grep -F "${work_dir}" || true)
	fi

	# The provider prompt is answered with an endless stream of empty
	# lines. The pipefail setting is turned off for the pipeline:
	# "yes" is killed with SIGPIPE as soon as mkarchiso is done, and
	# that must not be taken for a failed build. The status of
	# mkarchiso itself is the one that counts.
	set +o pipefail
	yes '' | NOCONFIRM=1 mkarchiso \
		-v \
		-C "${PROFILE_DIR}/pacman.conf" \
		-o "${SCRIPT_DIR}/out" \
		"${PROFILE_DIR}"
	local build_status="${PIPESTATUS[1]}"
	set -o pipefail

	if (( build_status != 0 )); then
		die "mkarchiso failed with ${build_status}."
	fi

	log "ISO built."
}

# ---------------------------------------------------------------------------
# Main.
# ---------------------------------------------------------------------------
main() {
	mkdir -p "${WORK_DIR}"

	check_host
	import_cachyos_keyring

	if (( DO_DEPS_ONLY )); then
		log "Dependencies are ready."
		return 0
	fi

	build_aur_packages
	configure_local_repo
	stage_runtime_files
	check_file_conflicts

	if (( DO_ISO )); then
		build_iso
	else
		log "Skipping the ISO build as requested."
	fi

	log "Done."
	ls -lh "${SCRIPT_DIR}/out"/*.iso 2>/dev/null || true
}

main "$@"
