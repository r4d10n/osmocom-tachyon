# Bring-up

Human procedure for one session of this Osmocom 2G port. What the stack is:
`docs/ARCHITECTURE.md`. Frequencies, PLMN, and the sample rate:
`docs/RADIO.md`. Agent limits: `AGENTS.md`.

Do not invent kernel module parameters or register writes. `scripts/e310-session.sh`
is the source of those parameters. If a value is not in that script, stop and
read it. Do not guess a register.

The session script follows the Tachyon duplex rung: `giggle_gem_mux`, then
`giggle_gem_bridge`, `STRICT=1`, CS12, rate 3250000.

## 1. Build

From the repository root:

```sh
make fetch && make build
```

`scripts/fetch.sh` retrieves the Osmocom sources. `scripts/build.sh` installs a
matched set into `$REPO/prefix` (`./prefix`). Do not install over the system
libosmocore 1.5.1. UHD stays the system 4.9 in `/usr`. Component tags are in
`scripts/versions.env`. Host-library defaults are in `scripts/env.sh`.

| Variable | Path |
|---|---|
| `UHD_MODULE_PATH` | `/opt1/exp/ant/SoapyUHD/build/libsoapySupport.so` |
| `SOAPY_SDR_PLUGIN_PATH` | `/opt1/exp/ant/tachyon-prerelease/host/soapy/build` |

`SOAPY_SDR_PLUGIN_PATH` must contain `libtachyonSupport.so`. If either file is
missing, say so and exit. Do not rebuild Tachyon gateware from this repo.

## 2. Configs

Generate the Osmocom configs, or check the configs already in the tree, before
a dry run. Device args for the two radios live in `configs/device-args-e310.txt`
and `configs/device-args-fusby.txt`. The unit tests check those files when they
are present.

Leave sample rate and TX gain to the session script. During a session,
`osmo-trx` `set_tx_gain` does not reach the E310: `control=none` has no iio
handle once the bridge is up.

## 3. Dry run

Dry-run before RF. These commands must not key a transmitter:

```sh
python3 -m unittest discover -s tests -v
scripts/run-stack.sh --check
scripts/e310-session.sh --check
```

`scripts/e310-session.sh --dry-run` must not key a transmitter either.

`scripts/run-stack.sh` without `--radio e310` or `--radio fusby` must not key
a transmitter. Do not pass either radio flag until the operator has confirmed
the channel. The default channel is in `docs/RADIO.md`.

## 4. Live session

Run a live session only after the operator has confirmed the channel and passed
`--radio e310` or `--radio fusby`.

Transmitting is not the default. It is `scripts/e310-session.sh --up` after
`CONFIRM_RADIO=yes`, then `scripts/run-stack.sh --up`. `--up` without the radio
flag must not key a transmitter.

Order:

| Step | Where | What |
|---|---|---|
| 1 | Board, SSH up | Preflight magic |
| 2 | Board, SSH up | Set rate, LOs, bandwidth, gain |
| 3 | One board chain | Load `giggle_gem_mux` |
| 4 | Same chain | Load `giggle_gem_bridge` |
| 5 | Host | Pin permanent ARP on `enp2s0` |
| 6 | Same chain | Arm RX |
| 7 | Host | Start the Osmocom processes |
| 8 | Host, then board | Stop, in reverse |

Steps 3, 4, and 6 are one remote shell chain with a dead-man timer. SSH dies
when the bridge loads, so arm RX inside that chain. Do not SSH again to arm RX.

### Preflight

`devmem 0x79120000` must read `0x47474C45` (ASCII `GGLE`). Anything else means
the SD card is not the Tachyon fast-path image. Stop. Do not flash, do not
rewrite `BOOT.bin`, and do not reboot the board from this repo.

```sh
ssh -o ConnectTimeout=6 -o StrictHostKeyChecking=no \
    -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
    root@192.168.8.10
```

The host data NIC is `enp2s0` at `192.168.8.1`. Leave the host NIC and the
board NIC at standard MTU. Never set either MTU to 9000. Jumbo frames hang the
E310 GEM/PHY until a physical power cycle. Cap any MTU probe at 2100.

### Set the radio while SSH still works

Set rate, both LOs, bandwidth, and TX gain before `giggle_gem_bridge` loads.
The writes are in `scripts/e310-session.sh`.

The AD9361 runs at 3250000 Hz. osmo-trx resamples 3:1 to the GSM 4-sample clock. Do not ask the board for 1083333. See `docs/RADIO.md`.

TX gain defaults to 50 dB attenuation (AD9361 `hardwaregain` `-50` dB, Soapy
gain `39.75`). A GSM BCCH is continuous. Do not start at 0 dB attenuation.

### Load the datapath and arm RX

Inside the dead-man chain, in order:

1. Load `giggle_gem_mux`.
2. Load `giggle_gem_bridge`.
3. Arm RX.

See `scripts/e310-session.sh` for every module parameter. Do not add any.
The rung is `STRICT=1`, CS12, rate 3250000.

`giggle_gem_bridge` cedes GEM transmit. While it is loaded the board cannot
SSH, ARP, or answer ping. That is the design. Poll the chain's log from the
host. Do not read `/proc/kmsg` over SSH. Use `dmesg` from the chain.

### Pin ARP, then start Osmocom

After the bridge is up, pin a permanent ARP entry for `192.168.8.10` on
`enp2s0`. Take the MAC from the neighbor entry learned while the board still
answered ARP.

```sh
ip neigh replace 192.168.8.10 lladdr "$MAC" nud permanent dev enp2s0
```

`ip link set` down deletes that entry. If `enp2s0` goes down, pin it again
after the link is up.

Then start the Osmocom processes. Do not run `pkill -f`.

## 5. Stop

This is the normal end of a session. Reverse the start order:

1. Stop `osmo-trx` first. It is the transmitter. Then stop the other Osmocom
   processes.
2. Unload `giggle_gem_bridge`, then `giggle_gem_mux`.
3. Mute the AD9361 TX (`hardwaregain` `-89.75`).
4. Leave SSH working. Confirm `root@192.168.8.10` answers.

The dead-man timer is what unloads the bridge if the host loses the session.
Do not leave `giggle_gem_bridge` loaded.
