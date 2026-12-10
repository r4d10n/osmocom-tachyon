#!/bin/bash
# Source this file. It only sets variables. It does not exec anything and does
# not enable set -e, so it is safe for an interactive shell.

if [[ -z "${REPO:-}" ]]; then
  _env_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  REPO="$(cd "${_env_dir}/.." && pwd)"
  unset _env_dir
fi

PREFIX="${REPO}/prefix"

# Put the prefix first, but do not grow PATH if this file is sourced twice.
case ":${PATH:-}:" in
  *":${PREFIX}/bin:"*) ;;
  *) PATH="${PREFIX}/bin${PATH:+:$PATH}" ;;
esac

case ":${LD_LIBRARY_PATH:-}:" in
  *":${PREFIX}/lib:"*) ;;
  *) LD_LIBRARY_PATH="${PREFIX}/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" ;;
esac

case ":${PKG_CONFIG_PATH:-}:" in
  *":${PREFIX}/lib/pkgconfig:"*) ;;
  *) PKG_CONFIG_PATH="${PREFIX}/lib/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}" ;;
esac

if [[ -z "${UHD_MODULE_PATH:-}" ]]; then
  UHD_MODULE_PATH="/opt1/exp/ant/SoapyUHD/build/libsoapySupport.so"
fi
if [[ -z "${SOAPY_SDR_PLUGIN_PATH:-}" ]]; then
  SOAPY_SDR_PLUGIN_PATH="/opt1/exp/ant/tachyon-prerelease/host/soapy/build"
fi

CONFIG_DIR="${REPO}/configs"
RUN_DIR="${REPO}/run"

export REPO PREFIX PATH LD_LIBRARY_PATH PKG_CONFIG_PATH
export UHD_MODULE_PATH SOAPY_SDR_PLUGIN_PATH
export CONFIG_DIR RUN_DIR
