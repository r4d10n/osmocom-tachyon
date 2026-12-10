#!/bin/bash
# Host packages that must already be on this machine. This script does
# not install them. No sudo, no package manager. If one is missing,
# ./configure fails.
#
#   gcc g++ make autoconf automake libtool pkg-config
#   talloc (libtalloc-dev, or whatever package provides talloc.pc)
#   fftw3 (fftw3 and fftw3f; osmo-trx multi-ARFCN is enabled by default)
#   boost (headers used by UHD)
#   libusb (libusb-1.0)
#   gnutls
#   sqlite (sqlite3; used by osmo-hlr and osmo-bsc)
#   libmnl
#   liburing
#   UHD 4.9 headers in /usr/include/uhd and the shared library
#   /usr/lib/libuhd.so (not the copy under /usr/local)
# Do not use /usr/local UHD: uhd_find_devices there links boost 1.80
# and is broken. pcsclite is already installed, so libosmocore keeps
# the default PC/SC support. Do not pass --disable-pcsc.
# Do not pass --enable-werror. Install prefix is $REPO/prefix, never /usr.
# 16 cores but only ~9 GiB free RAM: make -j is capped at 8, not nproc.
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=$(cd "${SCRIPT_DIR}/.." && pwd)
# shellcheck source=versions.env
source "${SCRIPT_DIR}/versions.env"

PREFIX="${REPO}/prefix"
SRC="${REPO}/src"
mkdir -p "${PREFIX}"

export PKG_CONFIG_PATH="${PREFIX}/lib/pkgconfig:${PKG_CONFIG_PATH:-}"
export LD_LIBRARY_PATH="${PREFIX}/lib:${LD_LIBRARY_PATH:-}"
export PATH="${PREFIX}/bin:${PATH}"

# 16 cores on this host, but only about 9 GiB RAM free. Linking osmo-trx
# (C++) at nproc OOMs. Cap the per-project job count at 8. Projects stay
# sequential; only the compile inside one project is parallel.
JOBS=8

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

prepare_src() {
	local name="$1"
	local tag dir
	tag=$(tag_of "${name}")
	dir="${SRC}/${name}"
	if [[ ! -d "${dir}/.git" ]]; then
		echo "error: ${dir} is missing; run scripts/fetch.sh" >&2
		exit 1
	fi
	if ! at_tag "${dir}" "${tag}"; then
		echo "error: ${name} is not at tag ${tag}; run scripts/fetch.sh" >&2
		exit 1
	fi
	printf '%s\n' "${dir}"
}

# systemd.pc on this host points unit files at /usr/lib/systemd/system.
# --with-systemdsystemunitdir=no keeps `make install` inside ${PREFIX}.
# libosmo-abis defaults ortp and DAHDI on; this host has neither, and both
# are hard configure errors. osmo-bts 1.12.0 defaults the trx PHY off.
build_one() {
	local name="$1"
	shift
	local dir tag
	dir=$(prepare_src "${name}")
	tag=$(tag_of "${name}")
	echo "==> ${name} ${tag}"
	(
		cd "${dir}"
		# Shallow clones often make git-version-gen emit UNKNOWN, and then
		# pkg-config versions fail the next project's >= check.
		if [[ ! -s .tarball-version ]]; then
			printf '%s\n' "${tag}" > .tarball-version
		fi
		autoreconf -fi
		./configure --prefix="${PREFIX}" "$@"
		make -j"${JOBS}"
		make install
	)
}

# pkg-config uhd must be the distro library in /usr, never /usr/local
# (uhd_find_devices there is linked to boost 1.80 and is broken).
ensure_usr_uhd() {
	local pc
	if [[ ! -e /usr/lib/libuhd.so ]]; then
		echo "error: /usr/lib/libuhd.so is missing; refusing /usr/local UHD" >&2
		exit 1
	fi
	if [[ ! -d /usr/include/uhd ]]; then
		echo "error: UHD 4.9 headers are missing from /usr/include/uhd" >&2
		exit 1
	fi
	pc=$(pkg-config --path uhd 2>/dev/null || true)
	if [[ -z "${pc}" || "${pc}" == /usr/local/* ]]; then
		export PKG_CONFIG_PATH="/usr/lib/pkgconfig:${PKG_CONFIG_PATH:-}"
		pc=$(pkg-config --path uhd 2>/dev/null || true)
	fi
	if [[ -z "${pc}" || "${pc}" == /usr/local/* ]]; then
		echo "error: pkg-config uhd is not the /usr build (found: ${pc:-none})" >&2
		exit 1
	fi
	echo "using uhd.pc ${pc}"
}

# osmo-trx 1.8.0 has no --with-uhd=PATH. PKG_CHECK_MODULES(UHD) fills
# UHD_CFLAGS and UHD_LIBS. Do not export those yourself: a pre-set
# UHD_CFLAGS makes the follow-up `uhd < 4.2` check succeed, and configure
# then adds -lboost_thread (OS#5608). UHD 4.9 does not need that.
# PKG_CONFIG_ALLOW_SYSTEM_LIBS keeps -L/usr/lib, which pkg-config would
# otherwise strip, so the link does not pick /usr/local/lib/libuhd.so.
# Lime and USRP1 are explicitly off. bladeRF, IPC, and MS-TRX stay at
# their default (off). SSE stays at its default.
build_osmo_trx() {
	local dir
	dir=$(prepare_src osmo-trx)
	ensure_usr_uhd
	echo "==> osmo-trx ${OSMO_TRX_TAG}"
	(
		cd "${dir}"
		if [[ ! -s .tarball-version ]]; then
			printf '%s\n' "${OSMO_TRX_TAG}" > .tarball-version
		fi
		unset UHD_CFLAGS UHD_LIBS
		export PKG_CONFIG_ALLOW_SYSTEM_LIBS=1
		export PKG_CONFIG_ALLOW_SYSTEM_CFLAGS=1
		autoreconf -fi
		./configure --prefix="${PREFIX}" \
			--with-uhd \
			--without-lms \
			--without-usrp1 \
			--with-systemdsystemunitdir=no
		# No pipe: pipefail plus `head` can drop the line on SIGPIPE.
		uhd_line=$(grep -hE '^UHD_LIBS *=' Makefile Transceiver52M/Makefile 2>/dev/null || true)
		uhd_line=${uhd_line%%$'\n'*}
		if [[ -z "${uhd_line}" ]]; then
			uhd_line=$(grep -E "^UHD_LIBS='" config.log 2>/dev/null || true)
			uhd_line=${uhd_line%%$'\n'*}
		fi
		echo "osmo-trx ${uhd_line:-UHD_LIBS not found}"
		if [[ "${uhd_line}" != *"-L/usr/lib"* || "${uhd_line}" == *"/usr/local"* ]]; then
			echo "error: osmo-trx did not select /usr/lib/libuhd.so" >&2
			exit 1
		fi
		make -j"${JOBS}"
		make install
	)
}

build_named() {
	case "$1" in
	libosmocore | libosmo-netif)
		build_one "$1"
		;;
	libosmo-abis)
		build_one "$1" --disable-ortp --disable-dahdi
		;;
	libosmo-sigtran | osmo-mgw | osmo-hlr | osmo-msc | osmo-bsc)
		build_one "$1" --with-systemdsystemunitdir=no
		;;
	osmo-bts)
		build_one "$1" --enable-trx --disable-ortp --with-systemdsystemunitdir=no
		;;
	osmo-trx)
		build_osmo_trx
		;;
	*)
		echo "error: unknown project '$1'" >&2
		echo "known: ${NAMES[*]}" >&2
		echo "osmo-stp is produced by libosmo-sigtran, not a separate build" >&2
		exit 1
		;;
	esac
}

ONLY=""
if [[ $# -gt 1 ]]; then
	echo "error: unexpected arguments: $*" >&2
	exit 1
fi
if [[ $# -eq 1 ]]; then
	case "$1" in
	--only=*)
		ONLY="${1#--only=}"
		;;
	*)
		echo "error: unknown argument '$1' (expected --only=name)" >&2
		exit 1
		;;
	esac
	if [[ -z "${ONLY}" ]]; then
		echo "error: --only= needs a project name" >&2
		exit 1
	fi
fi

echo "install prefix: ${PREFIX}"
echo "pins: libosmocore ${LIBOSMOCORE_TAG}, libosmo-netif ${LIBOSMO_NETIF_TAG}, libosmo-abis ${LIBOSMO_ABIS_TAG}, libosmo-sigtran ${LIBOSMO_SIGTRAN_TAG}, osmo-mgw ${OSMO_MGW_TAG}, osmo-hlr ${OSMO_HLR_TAG}, osmo-msc ${OSMO_MSC_TAG}, osmo-bsc ${OSMO_BSC_TAG}, osmo-bts ${OSMO_BTS_TAG}, osmo-trx ${OSMO_TRX_TAG}"

if [[ -n "${ONLY}" ]]; then
	build_named "${ONLY}"
else
	for name in "${NAMES[@]}"; do
		build_named "${name}"
	done
fi

echo "install prefix: ${PREFIX}"
trx_found=0
for candidate in "${PREFIX}/bin/osmo-trx-uhd" "${PREFIX}/bin/osmo-trx"; do
	if [[ -e "${candidate}" ]]; then
		echo "osmo-trx binary: ${candidate}"
		trx_found=1
	fi
done
if [[ "${trx_found}" -eq 0 ]]; then
	echo "osmo-trx binary: neither osmo-trx-uhd nor osmo-trx is present"
fi
for bin in osmo-bts-trx osmo-bsc osmo-msc osmo-hlr osmo-mgw osmo-stp; do
	if [[ -e "${PREFIX}/bin/${bin}" ]]; then
		echo "present: ${PREFIX}/bin/${bin}"
	else
		echo "absent: ${PREFIX}/bin/${bin}"
	fi
done
