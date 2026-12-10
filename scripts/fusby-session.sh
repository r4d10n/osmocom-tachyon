#!/bin/bash
# fusby-session.sh — Pluto fusby hold for osmo-trx (driver=tachyon_usb).
# --check (default) prints the plan and exits 0. Does not start the session.
# --up and --down require CONFIRM_RADIO=yes and call fusby_hold_session.sh.
# SPDX-License-Identifier: AGPL-3.0-or-later
set -euo pipefail

REPO=$(cd "$(dirname "$0")/.." && pwd)
TACHYON=${TACHYON:-/opt1/exp/ant/tachyon-prerelease}
HOLD=$TACHYON/host/tools/fusby_hold_session.sh
# Same GSM1800 default as e310-session.sh / tests/gsm.py dcs1800 (ARFCN 824).
ARFCN=824
DEF_UL=$((1710200000 + 200000 * (ARFCN - 512)))
DEF_DL=$((DEF_UL + 95000000))
DL_HZ=${DL_HZ:-$DEF_DL}
UL_HZ=${UL_HZ:-$DEF_UL}
RATE=1083333
SESSION_S=${SESSION_S:-7200}
# fusby_hold_session.sh: up <rate_hz> <lo_hz> <backstop_s> [frames_per_xfer]
# The 5th argument is the daemon's FUSBY_FRAMES_PER_XFER. The host driver must use the same.
FPX=1

usage() {
    echo "usage: $0 [--check|--up|--down]" >&2
    echo "  --check   print the plan (default). Does not start fusby." >&2
    echo "  --up|--down   require CONFIRM_RADIO=yes" >&2
    exit 2
}

MODE=check
case "${1:---check}" in
    --check|check) MODE=check ;;
    --up) MODE=up ;;
    --down) MODE=down ;;
    -h|--help) usage ;;
    *) usage ;;
esac

case "$SESSION_S" in ''|*[!0-9]*) echo "fusby-session: SESSION_S must be an integer" >&2; exit 2 ;; esac
case "$DL_HZ" in ''|*[!0-9]*) echo "fusby-session: DL_HZ must be an integer" >&2; exit 2 ;; esac
case "$UL_HZ" in ''|*[!0-9]*) echo "fusby-session: UL_HZ must be an integer" >&2; exit 2 ;; esac

# The hold tool takes one LO. fusby_session.sh writes that value to both
# altvoltage0 (RX) and altvoltage1 (TX). This wrapper passes the downlink.
# UL_HZ is printed so the operator can see the paired uplink; it is not a second LO.
# FUSBY_SESSION_IDLE_S is the tool's own knob (default 45 s, which drops the gadget
# if nothing streams). Default it to SESSION_S so osmo-trx can open after --up returns.
FUSBY_SESSION_IDLE_S=${FUSBY_SESSION_IDLE_S:-$SESSION_S}

need_confirm() {
    [ "${CONFIRM_RADIO:-}" = yes ] || {
        echo "fusby-session: refusing $1 without CONFIRM_RADIO=yes" >&2
        exit 1
    }
}

print_plan() {
    echo "fusby-session check  (does not call the hold tool)"
    echo "repo=$REPO"
    echo "tool=$HOLD"
    echo "rate=$RATE lo=$DL_HZ (DL; the tool has one LO, written to RX and TX) ul_hz=$UL_HZ (not programmed) backstop_s=$SESSION_S frames_per_xfer=$FPX"
    echo "FUSBY_SESSION_IDLE_S=$FUSBY_SESSION_IDLE_S"
    echo "note: fusby_hold_session.sh CLI matches up <rate_hz> <lo_hz> <backstop_s> [frames_per_xfer] | down"
    echo "up:   CONFIRM_RADIO=yes FUSBY_SESSION_IDLE_S=$FUSBY_SESSION_IDLE_S bash $HOLD up $RATE $DL_HZ $SESSION_S $FPX"
    echo "down: CONFIRM_RADIO=yes bash $HOLD down"
}

case "$MODE" in
    check)
        print_plan
        exit 0
        ;;
    up)
        need_confirm --up
        [ -f "$HOLD" ] || { echo "fusby-session: missing $HOLD" >&2; exit 1; }
        export FUSBY_SESSION_IDLE_S
        bash "$HOLD" up "$RATE" "$DL_HZ" "$SESSION_S" "$FPX"
        ;;
    down)
        need_confirm --down
        [ -f "$HOLD" ] || { echo "fusby-session: missing $HOLD" >&2; exit 1; }
        bash "$HOLD" down
        ;;
esac
