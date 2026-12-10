#!/bin/bash
# e310-session.sh — ANTSDR E310 duplex session for osmo-trx (session=external).
# --check (default) prints the plan and exits 0. No SSH, no RF, no module loads.
# --up and --down require CONFIRM_RADIO=yes. Never reboot, never flash, never set MTU.
# SPDX-License-Identifier: AGPL-3.0-or-later
set -euo pipefail

REPO=$(cd "$(dirname "$0")/.." && pwd)
TACHYON=${TACHYON:-/opt1/exp/ant/tachyon-prerelease}
BOARD=${BOARD:-192.168.8.10}
IFACE=${IFACE:-enp2s0}
# GSM1800 ARFCN 824 (tests/gsm.py dcs1800): UL = 1710.2e6 + 0.2e6*(N-512), DL = UL + 95e6.
ARFCN=824
DEF_UL=$((1710200000 + 200000 * (ARFCN - 512)))
DEF_DL=$((DEF_UL + 95000000))
DL_HZ=${DL_HZ:-$DEF_DL}
UL_HZ=${UL_HZ:-$DEF_UL}
RATE=3250000
RF_BW=1400000
TX_ATTEN_DB=${TX_ATTEN_DB:-50}
RX_GAIN=${RX_GAIN:-40}
SESSION_S=${SESSION_S:-7200}
# gnb_antsdr_s3.sh: DEADMAN_S=$((SECS + DEADMAN_MARGIN)), DEADMAN_MARGIN default 600.
DEADMAN_MARGIN=${DEADMAN_MARGIN:-600}
# gnb_antsdr_s3.sh appends these. The rung's own insmod line already has sg_k=64 sg_depth=6;
# a repeated module parameter is the caller's last value (the gNB passes these).
MUX_ARGS=${MUX_ARGS:-sg_k=4 sg_depth=15}
GATE_TRACE=${GATE_TRACE:-5}
KT_NICE=${KT_NICE:--20}
GO_S=90
# giggle_gem_bridge.c rejects secs outside 1..3600. board_duplex_rung.sh passes its 4th
# argument through as that insmod parameter, so a 7200 s request cannot be one rung.
BRIDGE_SECS_MAX=3600

TL=$TACHYON/host/dvb/tx_ladder_tools
MODS=$TACHYON/firmware/giggle/modules
SSHO=(-o ConnectTimeout=6 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ForwardX11=no)

usage() {
    echo "usage: $0 [--check|--up|--down]" >&2
    echo "  --check   print the plan (default). No SSH, no RF." >&2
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

int() { case "$2" in ''|*[!0-9]*) echo "e310-session: $1 must be an integer" >&2; exit 2 ;; esac; }
int TX_ATTEN_DB "$TX_ATTEN_DB"
int RX_GAIN "$RX_GAIN"
int SESSION_S "$SESSION_S"
int DEADMAN_MARGIN "$DEADMAN_MARGIN"
int DL_HZ "$DL_HZ"
int UL_HZ "$UL_HZ"
case "${MUX_ARGS}${BRIDGE_ARGS:-}" in *"'"*) echo "e310-session: MUX_ARGS/BRIDGE_ARGS must not contain single quotes" >&2; exit 2 ;; esac

# board_duplex_rung.sh tx_gain is hardwaregain in dB, negative (gnb ENB_TX_GAIN, rung default -34).
TX_HW=$((-TX_ATTEN_DB))
if [ "$TX_HW" -gt 0 ]; then
    echo "e310-session: refusing positive TX hardwaregain $TX_HW" >&2
    exit 1
fi

RUNG_S=$SESSION_S
if [ "$RUNG_S" -gt "$BRIDGE_SECS_MAX" ]; then
    RUNG_S=$BRIDGE_SECS_MAX
fi
if [ "$RUNG_S" -lt 2 ]; then
    echo "e310-session: SESSION_S=$SESSION_S is under board_duplex_rung.sh's minimum of 2" >&2
    exit 2
fi
DEADMAN_S=$((RUNG_S + DEADMAN_MARGIN))
BN=${BRIDGE_NICE--20}

bsh() { ssh "${SSHO[@]}" "root@$BOARD" "$@" 2> >(grep -vE 'X11 forwarding request failed|Permanently added' >&2); }

need_confirm() {
    [ "${CONFIRM_RADIO:-}" = yes ] || {
        echo "e310-session: refusing $1 without CONFIRM_RADIO=yes" >&2
        exit 1
    }
}

PUSH_FILES=(
    "$MODS/giggle_gem_mux/giggle_gem_mux.ko"
    "$MODS/giggle_gem_bridge/giggle_gem_bridge.ko"
    "$TL/board_duplex_rung.sh"
    "$TL/ad9361_rate"
)

# Remote sh. 3250000 is above the AD9361 FIR edge, so ad9361_rate writes
# sampling_frequency directly (ad9361_rate.c). A rate under ~2.083 MS/s would
# need libad9361's FIR design instead, which this session does not use.
RF_SH='set -eu
RATE=$1; RFBW=$2; DL=$3; UL=$4; TXG=$5; RXG=$6
case "$TXG" in
    -*|0) ;;
    *) echo "e310-session: refusing positive TX hardwaregain $TXG" >&2; exit 1 ;;
esac
[ -x /root/ad9361_rate ] || chmod +x /root/ad9361_rate
act=$(/root/ad9361_rate "$RATE") || { echo "e310-session: ad9361_rate $RATE failed" >&2; exit 1; }
rxact=$(iio_attr -i -c ad9361-phy voltage0 sampling_frequency | tail -1)
txact=$(iio_attr -o -c ad9361-phy voltage0 sampling_frequency | tail -1)
near() { d=$(($1 - $2)); [ "$d" -lt 0 ] && d=$((-d)); [ "$d" -le 1 ]; }
near "$act" "$RATE" || { echo "e310-session: rate helper read $act, want $RATE" >&2; exit 1; }
near "$rxact" "$RATE" || { echo "e310-session: RX sampling_frequency $rxact, want $RATE" >&2; exit 1; }
near "$txact" "$RATE" || { echo "e310-session: TX sampling_frequency $txact, want $RATE" >&2; exit 1; }
iio_attr -i -c ad9361-phy voltage0 rf_bandwidth "$RFBW" >/dev/null
iio_attr -o -c ad9361-phy voltage0 rf_bandwidth "$RFBW" >/dev/null
iio_attr -d ad9361-phy ensm_mode fdd >/dev/null
iio_attr -c ad9361-phy altvoltage0 frequency "$UL" >/dev/null
iio_attr -c ad9361-phy altvoltage1 frequency "$DL" >/dev/null
iio_attr -c ad9361-phy altvoltage0 powerdown 0 >/dev/null
iio_attr -c ad9361-phy altvoltage1 powerdown 0 >/dev/null
iio_attr -o -c ad9361-phy voltage0 hardwaregain "$TXG" >/dev/null
iio_attr -i -c ad9361-phy voltage0 gain_control_mode manual >/dev/null
iio_attr -i -c ad9361-phy voltage0 hardwaregain "$RXG" >/dev/null
echo RF_OK
'

# Bandwidth again after the rung: ad9361_set_bb_rate runs inside the rung and can replace it.
# SSH still works until dx.go (MUX_UP is before the bridge).
BW_SH='set -eu
iio_attr -i -c ad9361-phy voltage0 rf_bandwidth "$1" >/dev/null
iio_attr -o -c ad9361-phy voltage0 rf_bandwidth "$1" >/dev/null
echo BW_OK
'

RUNG_CMD="rm -f /root/dx.go /root/dx_rung.log; STRICT=1 GATE_TRACE=${GATE_TRACE} KT_NICE=${KT_NICE} BRIDGE_NICE='${BN}' RX_GAIN=${RX_GAIN} DEADMAN_S=${DEADMAN_S} MUX_ARGS='${MUX_ARGS}' BRIDGE_ARGS='${BRIDGE_ARGS:-}' nohup sh /root/board_duplex_rung.sh ${RATE} cs12 cs12 ${RUNG_S} ${DL_HZ} ${TX_HW} ${UL_HZ} go:${GO_S} > /root/dx_rung.log 2>&1 & echo \$! > /root/dx.pid"

DOWN_SH='set -u
if lsmod | grep -q "^giggle_gem_bridge"; then
    rmmod giggle_gem_bridge
fi
if ! grep -q RUNG_DONE /root/dx_rung.log 2>/dev/null; then
    if [ -f /root/dx.pid ]; then
        pid=$(cat /root/dx.pid)
        kill "$pid" 2>/dev/null || true
        i=0
        while [ "$i" -lt 5 ]; do
            kill -0 "$pid" 2>/dev/null || break
            sleep 1
            i=$((i + 1))
        done
    fi
fi
rmmod giggle_gem_bridge 2>/dev/null || true
if lsmod | grep -q "^giggle_gem_mux"; then
    rmmod giggle_gem_mux
fi
iio_attr -o -c ad9361-phy voltage0 hardwaregain -89.75 >/dev/null 2>&1 || true
iio_attr -o -c ad9361-phy voltage1 hardwaregain -89.75 >/dev/null 2>&1 || true
rm -f /root/dx.go
if lsmod | grep -q "^giggle_gem"; then
    echo STILL_LOADED >&2
    lsmod | grep "^giggle_gem" >&2
    exit 1
fi
echo DOWN_OK
'

ssh_line() {
    printf 'ssh'
    local o
    for o in "${SSHO[@]}"; do printf ' %q' "$o"; done
    printf ' %q %q' "root@$BOARD" "$*"
}

print_plan() {
    echo "e310-session check  (no SSH, no RF, no insmod)"
    echo "repo=$REPO tachyon=$TACHYON"
    echo "board=$BOARD iface=$IFACE arfcn=$ARFCN rate=$RATE rf_bw=$RF_BW"
    echo "dl_hz=$DL_HZ ul_hz=$UL_HZ tx_atten_db=$TX_ATTEN_DB tx_hardwaregain=$TX_HW rx_hardwaregain=$RX_GAIN"
    if [ "$SESSION_S" -gt "$BRIDGE_SECS_MAX" ]; then
        echo "note: SESSION_S=$SESSION_S but giggle_gem_bridge secs is 1..${BRIDGE_SECS_MAX} (giggle_gem_bridge.c); rung rx_secs=$RUNG_S"
    else
        echo "rung rx_secs=$RUNG_S (SESSION_S=$SESSION_S)"
    fi
    echo "DEADMAN_S=$DEADMAN_S (rung rx_secs + DEADMAN_MARGIN=$DEADMAN_MARGIN; mux deadman_s, disarmed by rmmod)"
    echo "GGLE test: $(ssh_line "devmem 0x79120000")  # require exactly 0x47474C45"
    echo "module gate: $(ssh_line "lsmod | grep -E ^giggle_gem")  # refuse if any giggle_gem module is loaded"
    local f b
    for f in "${PUSH_FILES[@]}"; do
        b=$(basename "$f")
        echo "push: [ -f $f ] && ssh ... 'cat > /root/$b' < $f  # skip if md5 matches"
    done
    echo "MAC: BOARD_MAC or \`ip neigh show $BOARD\` (ping -c1 -W2 once if the neighbour cache is empty). Exit 1 if unknown, before the rung."
    echo "RF (before the rung, while SSH works):"
    echo "$(ssh_line "sh -s -- $RATE $RF_BW $DL_HZ $UL_HZ $TX_HW $RX_GAIN")"
    echo "$RF_SH" | sed 's/^/    /'
    echo "rung: $(ssh_line "$RUNG_CMD")"
    echo "wait: grep MUX_UP /root/dx_rung.log  (timeout 30s). RUNG_ERR aborts. Do not touch dx.go yet."
    echo "RF bandwidth again (ad9361_set_bb_rate inside the rung can replace it; bridge is not loaded yet):"
    echo "$(ssh_line "sh -s -- $RF_BW")"
    echo "ARP: sudo -n ip neigh replace $BOARD lladdr \"\$BOARD_MAC\" dev $IFACE nud permanent"
    echo "     on failure: kill /root/dx.pid, rmmod mux, TX hardwaregain -89.75, do not touch dx.go"
    echo "go:  $(ssh_line "touch /root/dx.go")  # rung arms the bridge; SSH dies by design"
    echo "READY rate=$RATE dl=$DL_HZ ul=$UL_HZ tx_hardwaregain=$TX_HW rung_s=$RUNG_S"
    echo "down: CONFIRM_RADIO=yes; if SSH works, rmmod bridge then mux (kill dx.pid only while the bridge is not up),"
    echo "      TX hardwaregain -89.75 (voltage0 and voltage1), delete the permanent ARP entry."
    echo "      if SSH fails: the bridge holds GEM TX until the rung rmmods it after rx_secs."
    echo "      Wait up to SESSION_S+DEADMAN_MARGIN for that stop. No reboot, no power cycle, no flash."
}

learn_mac() {
    if [ -n "${BOARD_MAC:-}" ]; then
        return 0
    fi
    BOARD_MAC=$(ip neigh show "$BOARD" 2>/dev/null | sed -n 's/.* lladdr \([0-9a-fA-F:]*\).*/\1/p' | head -1 || true)
    if [ -z "$BOARD_MAC" ]; then
        ping -c1 -W2 "$BOARD" >/dev/null 2>&1 || true
        BOARD_MAC=$(ip neigh show "$BOARD" 2>/dev/null | sed -n 's/.* lladdr \([0-9a-fA-F:]*\).*/\1/p' | head -1 || true)
    fi
    if [ -z "$BOARD_MAC" ]; then
        echo "e310-session: BOARD_MAC is unset and ip neigh has no lladdr for $BOARD. Not loading the bridge." >&2
        exit 1
    fi
}

push_files() {
    local f b local_md remote_md
    for f in "${PUSH_FILES[@]}"; do
        [ -f "$f" ] || { echo "e310-session: missing $f" >&2; exit 1; }
        b=$(basename "$f")
        local_md=$(md5sum < "$f" | cut -c1-32)
        remote_md=$(bsh "md5sum /root/$b 2>/dev/null" | cut -c1-32 || true)
        if [ "$local_md" = "$remote_md" ]; then
            continue
        fi
        bsh "cat > /root/$b" < "$f"
    done
}

arp_pin() {
    sudo -n ip neigh replace "$BOARD" lladdr "$BOARD_MAC" dev "$IFACE" nud permanent
}

arp_del() {
    sudo -n ip neigh del "$BOARD" dev "$IFACE" 2>/dev/null || true
    if ip neigh show "$BOARD" dev "$IFACE" 2>/dev/null | grep -q lladdr; then
        echo "e310-session: permanent neighbour $BOARD on $IFACE is still present (sudo -n ip neigh del failed)" >&2
        return 1
    fi
}

mute_and_unload() {
    bsh 'sh -s' <<EOF
$DOWN_SH
EOF
}

abort_before_bridge() {
    # Mux may already be up (MUX_UP). Bridge is not, so SSH still works. Do not reboot.
    bsh 'sh -s' <<EOF || true
$DOWN_SH
EOF
}

cmd_up() {
    need_confirm --up
    if ! sudo -n true 2>/dev/null; then
        echo "e310-session: sudo -n is not available; the ARP pin on $IFACE needs passwordless sudo. Not starting." >&2
        exit 1
    fi
    learn_mac
    local magic loaded
    magic=$(bsh 'devmem 0x79120000' | tr -d '[:space:]')
    if [ "$magic" != "0x47474C45" ]; then
        echo "e310-session: devmem 0x79120000 is '${magic}', want exactly 0x47474C45 (GGLE). Not flashing, not rebooting." >&2
        exit 1
    fi
    loaded=$(bsh "lsmod | grep -E '^giggle_gem' || true")
    if [ -n "$loaded" ]; then
        echo "e310-session: a giggle_gem module is already loaded. Run --down first." >&2
        echo "$loaded" >&2
        exit 1
    fi
    push_files
    bsh sh -s -- "$RATE" "$RF_BW" "$DL_HZ" "$UL_HZ" "$TX_HW" "$RX_GAIN" <<EOF
$RF_SH
EOF
    bsh "$RUNG_CMD"
    local i saw=0
    for i in $(seq 1 60); do
        if bsh "grep -qE 'MUX_UP|RUNG_ERR' /root/dx_rung.log"; then
            saw=1
            break
        fi
        sleep 0.5
    done
    if [ "$saw" != 1 ] || ! bsh "grep -q MUX_UP /root/dx_rung.log"; then
        echo "e310-session: board bring-up failed (no MUX_UP in 30s): $(bsh 'tail -3 /root/dx_rung.log' | tr '\n' ' ')" >&2
        abort_before_bridge
        exit 1
    fi
    if bsh "grep -q RUNG_ERR /root/dx_rung.log"; then
        echo "e310-session: rung error: $(bsh 'tail -3 /root/dx_rung.log' | tr '\n' ' ')" >&2
        abort_before_bridge
        exit 1
    fi
    if ! bsh sh -s -- "$RF_BW" <<EOF
$BW_SH
EOF
    then
        echo "e310-session: RF bandwidth $RF_BW did not stick after the rung's rate set. Not loading the bridge." >&2
        abort_before_bridge
        exit 1
    fi
    if ! arp_pin; then
        echo "e310-session: sudo -n ip neigh replace failed for $BOARD on $IFACE. Not loading the bridge." >&2
        abort_before_bridge
        exit 1
    fi
    bsh "touch /root/dx.go"
    echo "READY rate=$RATE dl=$DL_HZ ul=$UL_HZ tx_hardwaregain=$TX_HW rung_s=$RUNG_S"
}

cmd_down() {
    need_confirm --down
    local wait_s=$((SESSION_S + DEADMAN_MARGIN))
    if ! bsh true >/dev/null 2>&1; then
        echo "e310-session: no SSH to root@$BOARD. giggle_gem_bridge has GEM TX, so the board answers neither SSH nor ARP until board_duplex_rung.sh rmmods the bridge (after rx_secs=$RUNG_S). Not rebooting, not flashing. Waiting up to ${wait_s}s for that stop." >&2
        local t0 now
        t0=$(date +%s)
        while true; do
            if bsh true >/dev/null 2>&1; then
                break
            fi
            now=$(date +%s)
            if [ $((now - t0)) -ge "$wait_s" ]; then
                echo "e310-session: still no SSH after ${wait_s}s. The bridge is still loaded or the mux dead-man has not been disarmed. This script will not reboot." >&2
                exit 1
            fi
            sleep 3
        done
    fi
    mute_and_unload
    if ! sudo -n true 2>/dev/null; then
        echo "e310-session: modules unloaded, but sudo -n is not available so the permanent ARP entry on $IFACE was not deleted." >&2
        exit 1
    fi
    arp_del
    echo "e310-session: down"
}

case "$MODE" in
    check) print_plan; exit 0 ;;
    up) cmd_up ;;
    down) cmd_down ;;
esac
