#!/bin/bash
# Software stack only. Does not call e310-session.sh or fusby-session.sh and
# does not SSH. --radio is accepted and ignored: the radio session is separate.
if [[ "${BASH_SOURCE[0]}" != "$0" ]]; then
  echo "run-stack.sh must be executed, not sourced" >&2
  return 1
fi
set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/env.sh"

usage() {
  cat <<EOF
usage: run-stack.sh [--check|--up] [--radio none]

  --check   verify configs, binaries, and plugin paths; print process order
            (default). Always exits 0. Does not start processes.
  --up      start the software stack. Requires CONFIRM_RADIO=yes.
            Does not bring up the radio. osmo-trx is last and opens the device
            named in the config.
  --radio   accepted as documentation. Changes nothing.
EOF
}

mode="check"
radio_seen=0
radio_val=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --check) mode="check" ;;
    --up) mode="up" ;;
    --radio)
      radio_seen=1
      if [[ $# -ge 2 && "$2" != --* ]]; then
        radio_val="$2"
        shift
      fi
      ;;
    --radio=*)
      radio_seen=1
      radio_val="${1#*=}"
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "unknown argument: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
  shift
done

CONFIG_NAMES=(
  osmo-stp.cfg
  osmo-hlr.cfg
  osmo-mgw.cfg
  osmo-msc.cfg
  osmo-bsc.cfg
  osmo-bts.cfg
  osmo-trx.cfg
)
BIN_NAMES=(
  osmo-stp
  osmo-hlr
  osmo-mgw
  osmo-msc
  osmo-bsc
  osmo-bts-trx
)

missing=0

check_config() {
  local name="$1"
  local path="${CONFIG_DIR}/${name}"
  if [[ -f "$path" ]]; then
    echo "ok      config ${path}"
  else
    echo "missing config ${path}"
    missing=$((missing + 1))
  fi
}

check_bin() {
  local name="$1"
  local path="${PREFIX}/bin/${name}"
  if [[ -x "$path" ]]; then
    echo "ok      binary ${path}"
  elif [[ -e "$path" ]]; then
    echo "missing binary (not executable) ${path}"
    missing=$((missing + 1))
  else
    echo "missing binary ${path}"
    missing=$((missing + 1))
  fi
}

check_plugin() {
  local var="$1"
  local val="$2"
  if [[ -e "$val" ]]; then
    echo "ok      ${var}=${val}"
  else
    echo "missing ${var}=${val}"
    missing=$((missing + 1))
  fi
}

trx_bin=""
if [[ -x "${PREFIX}/bin/osmo-trx-uhd" ]]; then
  trx_bin="${PREFIX}/bin/osmo-trx-uhd"
elif [[ -x "${PREFIX}/bin/osmo-trx" ]]; then
  trx_bin="${PREFIX}/bin/osmo-trx"
fi

echo "repo ${REPO}"
echo "prefix ${PREFIX}"
echo "software stack only. This script does not call e310-session.sh or fusby-session.sh and does not SSH."
echo "Radio bring-up is a separate step the operator runs first."
if [[ "$radio_seen" -eq 1 ]]; then
  echo "--radio ${radio_val:-<none>}: accepted, changes nothing. Radio is never started here."
fi

echo "configs:"
for _name in "${CONFIG_NAMES[@]}"; do
  check_config "$_name"
done

echo "binaries:"
for _name in "${BIN_NAMES[@]}"; do
  check_bin "$_name"
done
if [[ -n "$trx_bin" ]]; then
  echo "ok      binary ${trx_bin}"
else
  echo "missing binary ${PREFIX}/bin/osmo-trx-uhd"
  echo "missing binary ${PREFIX}/bin/osmo-trx (either osmo-trx-uhd or osmo-trx is enough)"
  missing=$((missing + 1))
fi

echo "plugins:"
check_plugin UHD_MODULE_PATH "$UHD_MODULE_PATH"
check_plugin SOAPY_SDR_PLUGIN_PATH "$SOAPY_SDR_PLUGIN_PATH"

echo "process order:"
echo "  1. osmo-stp -c osmo-stp.cfg"
echo "  2. osmo-hlr -c osmo-hlr.cfg"
echo "  3. osmo-mgw -c osmo-mgw.cfg"
echo "  4. osmo-msc -c osmo-msc.cfg"
echo "  5. osmo-bsc -c osmo-bsc.cfg"
echo "  6. osmo-bts-trx -c osmo-bts.cfg"
if [[ -n "$trx_bin" ]]; then
  echo "  7. $(basename "$trx_bin") -C osmo-trx.cfg"
else
  echo "  7. osmo-trx-uhd or osmo-trx -C osmo-trx.cfg"
fi
echo "osmo-trx is last because it opens the radio. -C is the config flag; -c is the channel count."

if [[ "$mode" == "check" ]]; then
  if [[ "$missing" -ne 0 ]]; then
    echo "check: ${missing} missing (not starting anything)"
  else
    echo "check: nothing missing (not starting anything)"
  fi
  exit 0
fi

if [[ "${CONFIRM_RADIO:-}" != "yes" ]]; then
  echo "refusing --up unless CONFIRM_RADIO=yes, because osmo-trx will open the device named in the config and that keys the transmitter if a session is already up." >&2
  exit 1
fi

if [[ "$missing" -ne 0 ]]; then
  echo "not starting; ${missing} missing item(s) above" >&2
  exit 1
fi

pid_alive() {
  local name="$1"
  local pidfile="${RUN_DIR}/${name}.pid"
  local pid
  [[ -f "$pidfile" ]] || return 1
  pid="$(tr -d '[:space:]' <"$pidfile" || true)"
  [[ "$pid" =~ ^[0-9]+$ ]] || return 1
  kill -0 "$pid" 2>/dev/null
}

for _name in osmo-stp osmo-hlr osmo-mgw osmo-msc osmo-bsc osmo-bts-trx osmo-trx osmo-trx-uhd; do
  if pid_alive "$_name"; then
    echo "${_name} already running (pidfile ${RUN_DIR}/${_name}.pid); run scripts/stop-stack.sh first" >&2
    exit 1
  fi
done

mkdir -p "$RUN_DIR"
for _name in "${CONFIG_NAMES[@]}"; do
  # Copies only. configs/ is never modified. cwd below is RUN_DIR so a
  # relative database path in the copied cfg is created under RUN_DIR.
  cp -f "${CONFIG_DIR}/${_name}" "${RUN_DIR}/${_name}"
done

hlr_extra=()
hlr_help="$("${PREFIX}/bin/osmo-hlr" --help 2>&1 || true)"
if grep -Eq -- '--database|(^|[[:space:]])-l[,[:space:]]' <<<"$hlr_help"; then
  hlr_extra=(-l "${RUN_DIR}/hlr.db")
  echo "osmo-hlr database: ${RUN_DIR}/hlr.db (-l)"
else
  _db="$(sed -n 's/^[[:space:]]*database[[:space:]]\+\([^[:space:]#]\+\).*/\1/p' "${RUN_DIR}/osmo-hlr.cfg" | head -n 1 || true)"
  _db="${_db#\"}"
  _db="${_db%\"}"
  _db="${_db#\'}"
  _db="${_db%\'}"
  if [[ -z "$_db" ]]; then
    echo "osmo-hlr: no -l and no database line; cwd ${RUN_DIR} so the default db lands there"
  elif [[ "$_db" == /* ]]; then
    echo "osmo-hlr: no -l and config database is absolute (${_db}); not editing configs/" >&2
  else
    mkdir -p "${RUN_DIR}/$(dirname "$_db")"
    echo "osmo-hlr: relative database ${_db} with cwd ${RUN_DIR}"
  fi
fi

started=0
start_one() {
  local name="$1"
  shift
  local log="${RUN_DIR}/${name}.log"
  local pidfile="${RUN_DIR}/${name}.pid"
  local pid _st _state
  local -a cmd
  : >"$log"
  # nohup so the script exiting does not deliver SIGHUP. Do not pass -D:
  # a daemonize parent would exit and fail the alive check below.
  # stdbuf keeps the death log from staying stuck in a block buffer.
  if command -v stdbuf >/dev/null 2>&1; then
    cmd=(nohup stdbuf -oL -eL "$@")
  else
    cmd=(nohup "$@")
  fi
  (
    cd "$RUN_DIR" || exit 1
    # env.sh exports, including UHD_MODULE_PATH and SOAPY_SDR_PLUGIN_PATH.
    exec env \
      UHD_MODULE_PATH="$UHD_MODULE_PATH" \
      SOAPY_SDR_PLUGIN_PATH="$SOAPY_SDR_PLUGIN_PATH" \
      "${cmd[@]}" </dev/null
  ) >>"$log" 2>&1 &
  pid=$!
  echo "$pid" >"$pidfile"
  sleep 0.3
  # A child that already exited is a zombie: kill -0 still succeeds.
  # State is the field after the final ") " in /proc/pid/stat.
  _state=""
  if [[ -r "/proc/${pid}/stat" ]]; then
    _st="$(cat "/proc/${pid}/stat" 2>/dev/null || true)"
    _state="${_st##*) }"
    _state="${_state%% *}"
  fi
  if ! kill -0 "$pid" 2>/dev/null || [[ "$_state" == "Z" || -z "$_state" ]]; then
    wait "$pid" 2>/dev/null || true
    echo "${name} died (pid ${pid}). last 30 lines of ${log}:" >&2
    tail -n 30 "$log" >&2 || true
    if [[ "$started" -ne 0 ]]; then
      echo "earlier processes left running; scripts/stop-stack.sh stops pidfiles" >&2
    fi
    exit 1
  fi
  started=$((started + 1))
  echo "started ${name} pid ${pid} log ${log}"
}

echo "starting software stack. osmo-trx is last and will open the device named in the config."
start_one osmo-stp "${PREFIX}/bin/osmo-stp" -c "${RUN_DIR}/osmo-stp.cfg"
if ((${#hlr_extra[@]})); then
  start_one osmo-hlr "${PREFIX}/bin/osmo-hlr" -c "${RUN_DIR}/osmo-hlr.cfg" "${hlr_extra[@]}"
else
  start_one osmo-hlr "${PREFIX}/bin/osmo-hlr" -c "${RUN_DIR}/osmo-hlr.cfg"
fi
start_one osmo-mgw "${PREFIX}/bin/osmo-mgw" -c "${RUN_DIR}/osmo-mgw.cfg"
start_one osmo-msc "${PREFIX}/bin/osmo-msc" -c "${RUN_DIR}/osmo-msc.cfg"
start_one osmo-bsc "${PREFIX}/bin/osmo-bsc" -c "${RUN_DIR}/osmo-bsc.cfg"
start_one osmo-bts-trx "${PREFIX}/bin/osmo-bts-trx" -c "${RUN_DIR}/osmo-bts.cfg"
# Pidfile is osmo-trx.pid for either binary so stop-stack.sh has one name.
start_one osmo-trx "$trx_bin" -C "${RUN_DIR}/osmo-trx.cfg"
echo "stack up. Radio session was not started."
