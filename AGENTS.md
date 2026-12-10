# AGENTS.md — Osmocom 2G on Tachyon

This repository is the host-side port of the Osmocom 2G stack onto Tachyon.
Follow these rules on every session. Stack layout is `docs/ARCHITECTURE.md`.
Radio values are `docs/RADIO.md`. The human procedure is `docs/BRINGUP.md`.

`$REPO` is the root of this repository.

## Board and host

The board is an ANTSDR E310 at `root@192.168.8.10`. The host data NIC is
`enp2s0`, address `192.168.8.1`.

Use these SSH options:

```sh
ssh -o ConnectTimeout=6 -o StrictHostKeyChecking=no \
    -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
    root@192.168.8.10
```

## Image check

Before any measurement or session, `devmem 0x79120000` on the board must read
`0x47474C45` (ASCII `GGLE`). Anything else means the SD card is not the
Tachyon fast-path image. Stop. Do not flash. Do not rewrite `BOOT.bin`. Do
not reboot the board from this repo.

That read is an SSH to the board. Do it only when this session asked for a
measurement or a radio session.

## MTU

Never set the host NIC or the board NIC MTU to 9000. Jumbo frames hang the
E310 GEM/PHY until a physical power cycle. The line-rate path is standard
MTU. Cap any MTU probe at 2100.

## RX bridge

`giggle_gem_bridge` cedes GEM transmit. While it is loaded the board cannot
SSH, ARP, or answer ping. That is the design.

A streaming session is one remote shell chain with a dead-man timer, then
poll for the log. Do not open a second SSH session and wait for it to answer.

After the bridge is up, pin a permanent ARP entry for `192.168.8.10` on
`enp2s0`. The board will not answer ARP. `ip link set` down deletes that
entry. If `enp2s0` goes down, pin the entry again after it is up.

## Processes and logs

Do not run `pkill -f`. Do not read `/proc/kmsg` over SSH. Use `dmesg`.

## Gain

TX gain for this GSM port defaults to 50 dB attenuation (AD9361
`hardwaregain` `-50` dB, Soapy gain `39.75`). A GSM BCCH is continuous. Do
not start at 0 dB attenuation.

The session script owns the gain. `osmo-trx` `set_tx_gain` during the session
does not reach the E310, because `control=none` has no iio handle once the
bridge is up. Set the gain over SSH before the bridge loads.

## Sample rate

For `tx-sps` 4 and `rx-sps` 4 the AD9361 rate is 3250000 Hz. osmo-trx resamples 3:1. Do not ask the board for 1083333. See `docs/RADIO.md`.

## Transmit

Default ARFCN 824 (GSM1800): downlink 1867.6 MHz, uplink 1772.6 MHz, PLMN
001/01. See `docs/RADIO.md`.

Do not transmit unless the operator passed the radio flag and confirmed the
channel. `scripts/run-stack.sh` without `--radio e310` or `--radio fusby`
must not key a transmitter.

## Stop

Stop `osmo-trx` first. It is the transmitter. Then unload the bridge and the
mux, mute the AD9361 TX (`hardwaregain` `-89.75`), and leave SSH working.
That is the normal end of a session. See `docs/BRINGUP.md`.

## Build

`scripts/build.sh` installs a matched Osmocom set into `$REPO/prefix`. Do not
install over the system libosmocore 1.5.1.

UHD is the system 4.9 in `/usr`. `UHD_MODULE_PATH` points at the SoapyUHD
antsdr-timing build, default
`/opt1/exp/ant/SoapyUHD/build/libsoapySupport.so`. `SOAPY_SDR_PLUGIN_PATH`
points at the Tachyon Soapy module, default
`/opt1/exp/ant/tachyon-prerelease/host/soapy/build` (the file there is
`libtachyonSupport.so`). If either file is missing, say so and exit. Do not
rebuild Tachyon gateware from this repo.

## What an agent may do

Without asking:

- Read the tree.
- Run the Python tests under `tests/`:

  ```sh
  python3 -m unittest discover -s tests -v
  ```

- Run `scripts/build.sh`.
- Run `scripts/fetch.sh`.

Do not do any of the following unless the user asked for it in this session:

- SSH to `192.168.8.10`.
- Load giggle modules.
- Start `osmo-trx` against the E310 or a Pluto.
- Change host routes.
- Flash.
- Reboot.
- `git push`.
- `git commit`.
