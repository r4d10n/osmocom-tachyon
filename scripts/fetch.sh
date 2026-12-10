#!/bin/bash
# Checkout the pinned Osmocom tree under $REPO/src. REPO is the directory
# that contains scripts/, taken from this file's path, not from the cwd.
# Nothing is installed here and nothing is written outside $REPO.
# osmo-stp is built from libosmo-sigtran. Do not clone a separate osmo-stp repo.
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=$(cd "${SCRIPT_DIR}/.." && pwd)
# shellcheck source=versions.env
source "${SCRIPT_DIR}/versions.env"

SRC="${REPO}/src"
PATCH="${REPO}/patches/osmo-trx/0001-uhd-soapytachyon.patch"
mkdir -p "${SRC}"

export GIT_TERMINAL_PROMPT=0

# libosmo-abis 2.2.0 PKG_CHECKs libosmo-netif >= 1.8.0, so netif is fetched
# and (in build.sh) built before abis. The older Osmocom list has them swapped.
NAMES=(
	libosmocore
	libosmo-netif
	libosmo-abis
	libosmo-sigtran
	osmo-mgw
	osmo-hlr
	osmo-msc
	osmo-bsc
	osmo-bts
	osmo-trx
)

tag_of() {
	case "$1" in
	libosmocore) printf '%s\n' "${LIBOSMOCORE_TAG}" ;;
	libosmo-netif) printf '%s\n' "${LIBOSMO_NETIF_TAG}" ;;
	libosmo-abis) printf '%s\n' "${LIBOSMO_ABIS_TAG}" ;;
	libosmo-sigtran) printf '%s\n' "${LIBOSMO_SIGTRAN_TAG}" ;;
	osmo-mgw) printf '%s\n' "${OSMO_MGW_TAG}" ;;
	osmo-hlr) printf '%s\n' "${OSMO_HLR_TAG}" ;;
	osmo-msc) printf '%s\n' "${OSMO_MSC_TAG}" ;;
	osmo-bsc) printf '%s\n' "${OSMO_BSC_TAG}" ;;
	osmo-bts) printf '%s\n' "${OSMO_BTS_TAG}" ;;
	osmo-trx) printf '%s\n' "${OSMO_TRX_TAG}" ;;
	*)
		echo "error: no tag for $1" >&2
		return 1
		;;
	esac
}

url_of() {
	case "$1" in
	libosmocore) printf '%s\n' "https://github.com/osmocom/libosmocore.git" ;;
	libosmo-netif) printf '%s\n' "https://github.com/osmocom/libosmo-netif.git" ;;
	libosmo-abis) printf '%s\n' "https://github.com/osmocom/libosmo-abis.git" ;;
	libosmo-sigtran) printf '%s\n' "https://github.com/osmocom/libosmo-sigtran.git" ;;
	osmo-mgw) printf '%s\n' "https://github.com/osmocom/osmo-mgw.git" ;;
	osmo-hlr) printf '%s\n' "https://github.com/osmocom/osmo-hlr.git" ;;
	osmo-msc) printf '%s\n' "https://github.com/osmocom/osmo-msc.git" ;;
	osmo-bsc) printf '%s\n' "https://github.com/osmocom/osmo-bsc.git" ;;
	osmo-bts) printf '%s\n' "https://github.com/osmocom/osmo-bts.git" ;;
	osmo-trx) printf '%s\n' "https://github.com/osmocom/osmo-trx.git" ;;
	*)
		echo "error: no url for $1" >&2
		return 1
		;;
	esac
}

# True when HEAD is the pinned tag. Shallow `git clone --branch <tag>`
# still answers `git describe --tags` and `rev-parse` of the tag commit.
at_tag() {
	local dir="$1"
	local tag="$2"
	local head described tagged
	head=$(git -C "${dir}" rev-parse HEAD 2>/dev/null) || return 1
	described=$(git -C "${dir}" describe --tags --exact-match HEAD 2>/dev/null || true)
	if [[ "${described}" == "${tag}" ]]; then
		return 0
	fi
	described=$(git -C "${dir}" describe --tags HEAD 2>/dev/null || true)
	if [[ "${described}" == "${tag}" ]]; then
		return 0
	fi
	if git -C "${dir}" rev-parse --verify --quiet "refs/tags/${tag}^{commit}" >/dev/null; then
		tagged=$(git -C "${dir}" rev-parse "refs/tags/${tag}^{commit}")
		if [[ "${head}" == "${tagged}" ]]; then
			return 0
		fi
	fi
	return 1
}

is_dirty() {
	local dir="$1"
	local dirty
	dirty=$(git -C "${dir}" status --porcelain 2>/dev/null | grep -v 'tarball-version' || true)
	[[ -n "${dirty}" ]]
}

sync_one() {
	local name="$1"
	local tag url dir
	tag=$(tag_of "${name}")
	url=$(url_of "${name}")
	dir="${SRC}/${name}"

	if [[ -e "${dir}" && ! -d "${dir}/.git" ]]; then
		echo "error: ${dir} exists and is not a git checkout; refusing to remove it" >&2
		exit 1
	fi

	if [[ -d "${dir}/.git" ]]; then
		if at_tag "${dir}" "${tag}"; then
			echo "leaving ${name} at ${tag}"
			return 0
		fi
		if is_dirty "${dir}"; then
			echo "error: ${dir} is dirty and is not at ${tag}; refusing to fetch" >&2
			exit 1
		fi
		echo "fetching ${name} ${tag}"
		git -C "${dir}" fetch --depth 1 origin tag "${tag}"
		git -c advice.detachedHead=false -C "${dir}" checkout --detach "${tag}"
		return 0
	fi

	echo "cloning ${name} ${tag} from ${url}"
	git -c advice.detachedHead=false clone --depth 1 --branch "${tag}" "${url}" "${dir}"
}

apply_trx_patch() {
	local dir="${SRC}/osmo-trx"
	local marker="${dir}/.uhd-soapytachyon-applied"

	if [[ ! -d "${dir}/.git" ]]; then
		echo "error: ${dir} is missing after fetch" >&2
		exit 1
	fi
	# Clone even when the patch file is not in the tree yet, then fail here.
	if [[ ! -f "${PATCH}" ]]; then
		echo "error: patch not applied: ${PATCH} is missing" >&2
		exit 1
	fi
	# GNU patch -R exits 0 on an unapplied patch: it prints
	# "Unreversed patch detected! Ignoring -R" and dry-runs forward.
	# The device enum in the header is the real check.
	if grep -q $'\tTACHYON,' "${dir}/Transceiver52M/device/uhd/UHDDevice.h"; then
		echo "osmo-trx patch already applied"
		return 0
	fi
	if is_dirty "${dir}"; then
		echo "error: ${dir} is dirty; refusing to apply ${PATCH}" >&2
		exit 1
	fi
	echo "applying ${PATCH}"
	patch --batch --forward -p1 -d "${dir}" -i "${PATCH}"
	touch "${marker}"
}

for name in "${NAMES[@]}"; do
	sync_one "${name}"
done
apply_trx_patch
echo "fetch done: ${SRC}"
