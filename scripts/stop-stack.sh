#!/bin/bash
# Stop pidfiles only. Does not pkill, unload kernel modules, or SSH.
if [[ "${BASH_SOURCE[0]}" != "$0" ]]; then
  echo "stop-stack.sh must be executed, not sourced" >&2
  return 1
fi
set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/env.sh"

reminder() {
  echo "reminder: if e310-session.sh --up was used, the operator still needs e310-session.sh --down."
  echo "osmo-trx should already be stopped before the bridge is unloaded."
  echo "this script does not unload kernel modules and does not SSH."
}

# quiet: skip the "no pidfile" line (alias names we do not always create).
stop_one() {
  local name="$1"
  local quiet="${2:-}"
  local pidfile="${RUN_DIR}/${name}.pid"
  local pid deadline
  if [[ ! -f "$pidfile" ]]; then
    if [[ "$quiet" != "quiet" ]]; then
      echo "no pidfile for ${name}"
    fi
    return 0
  fi
  pid="$(tr -d '[:space:]' <"$pidfile" || true)"
  if [[ ! "$pid" =~ ^[0-9]+$ ]] || [[ "$pid" -le 1 ]]; then
    echo "${name}: refusing pid '${pid}' in ${pidfile}" >&2
    rm -f "$pidfile"
    return 0
  fi
  if ! kill -0 "$pid" 2>/dev/null; then
    echo "${name} pid ${pid} is not running"
    rm -f "$pidfile"
    return 0
  fi
  echo "SIGTERM ${name} pid ${pid}"
  kill -TERM "$pid" 2>/dev/null || true
  deadline=$((SECONDS + 5))
  while (( SECONDS < deadline )); do
    if ! kill -0 "$pid" 2>/dev/null; then
      echo "stopped ${name}"
      rm -f "$pidfile"
      return 0
    fi
    sleep 0.2
  done
  echo "SIGKILL ${name} pid ${pid}"
  kill -KILL "$pid" 2>/dev/null || true
  sleep 0.2
  if kill -0 "$pid" 2>/dev/null; then
    echo "${name} pid ${pid} still alive after SIGKILL" >&2
    return 1
  fi
  rm -f "$pidfile"
  echo "killed ${name}"
}

rc=0
# Reverse of start: trx, then bts, bsc, msc, mgw, hlr, stp.
# osmo-trx-uhd / osmo-bts are aliases in case a pidfile used the binary name.
stop_one osmo-trx-uhd quiet || rc=1
stop_one osmo-trx || rc=1
stop_one osmo-bts-trx || rc=1
stop_one osmo-bts quiet || rc=1
stop_one osmo-bsc || rc=1
stop_one osmo-msc || rc=1
stop_one osmo-mgw || rc=1
stop_one osmo-hlr || rc=1
stop_one osmo-stp || rc=1
reminder
exit "$rc"
