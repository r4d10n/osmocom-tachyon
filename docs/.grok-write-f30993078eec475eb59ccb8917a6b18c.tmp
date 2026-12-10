# Architecture

This tree runs an Osmocom 2G cell on a Tachyon radio. Nothing in osmo-bts speaks SoapySDR. osmo-trx speaks UHD, and a UHD module turns that into SoapySDR.

Rates, gain, timestamps, MTU, and what `control=none` does not change are in [RADIO.md](RADIO.md).

## Sample path

```mermaid
flowchart LR
    BTS["osmo-bts-trx"] --> TRX["osmo-trx-uhd<br/>osmo-trx 1.8.0"]
    TRX --> UHD["UHD 4.9 multi_usrp"]
    UHD --> MOD["SoapyUHD<br/>libsoapySupport.so"]
    MOD --> SOAPY["SoapyTachyon"]
    SOAPY --> BOARD["ANTSDR E310 or Fusby"]
```

SoapyUHD is [github.com/r4d10n/SoapyUHD](https://github.com/r4d10n/SoapyUHD), branch `antsdr-timing`, commit `122d803` or later. The module file is `libsoapySupport.so`.

SoapyUHD publishes Soapy `getDriverKey()` as the UHD device `/name` and `getHardwareKey()` as the motherboard name `/mboards/0/name`.

## Two boards, one module

| Board | Driver key | Hardware key | Radio | How it is attached |
|---|---|---|---|---|
| ANTSDR E310 | `tachyon_eth` | `ANTSDR E310` | Zynq-7020, AD9361 | Gigabit Ethernet. Board `192.168.8.10`. Host data NIC `enp2s0` at `192.168.8.1`. Fast path is the giggle gateware. |
| Pluto fusby | `tachyon_usb` | `Fusby` | AD9363 | USB gadget. Optional second target of the same osmo-trx device type. |

The E310 boot mode in `uEnv.txt` may be `1r1t` or `2r2t`. This port is one channel. Do not configure a second TRX. The AD9361 runs at 3.25 MS/s and osmo-trx resamples 3:1 to the GSM clock. The rate rules are in [RADIO.md](RADIO.md).

## Why osmo-trx is patched

Stock osmo-trx 1.8.0 `parse_dev_type()` knows none of `tachyon_eth`, `tachyon_usb`, `ANTSDR E310`, or `Fusby`. Its map matches with `std::string::find`. The motherboard string `ANTSDR E310` contains the substring `E310`, so an unpatched osmo-trx classifies this board as an Ettus E3XX and calls `set_master_clock_rate(26e6)`. That call is wrong here.

`patches/osmo-trx/0001-uhd-soapytachyon.patch` adds a `TACHYON` device type. The match strings are `tachyon_eth`, `tachyon_usb`, `ANTSDR E310`, and `Fusby`, and they are tested before the Ettus `E310` entry. `std::map` order already sorts `ANTSDR E310` before `E310`; the patch has to insert the key or that order never matters.

The AD9361 has one baseband clock for TX and RX. osmo-trx's older 4/1 mode uses different TX and RX rates, so the `TACHYON` path is `tx-sps` 4 and `rx-sps` 4 only. The integer rate it must request is in [RADIO.md](RADIO.md).

## Processes

One BTS, one TRX, and the core network on the host. Tags are the osmocom mirror releases.

| Piece | Tag | Role here |
|---|---|---|
| libosmocore | 1.14.2 | Shared library. Built into the repo prefix. |
| libosmo-abis | 2.2.0 | A-bis between the BSC and the BTS. |
| libosmo-netif | 1.8.0 | Stream and packet helpers. |
| libosmo-sigtran | 2.3.0 | SCCP/M3UA and osmo-stp. osmo-msc 1.16 and osmo-bsc 1.15 require this pkg-config version. The libosmo-sccp mirror stops at 1.9.0. |
| osmo-mgw | 1.16.1 | Media gateway. |
| osmo-hlr | 1.9.5 | Home location register. |
| osmo-msc | 1.16.0 | Mobile switching center. |
| osmo-bsc | 1.15.0 | Base station controller. |
| osmo-bts | 1.12.0 | `osmo-bts-trx`. |
| osmo-trx | 1.8.0 | `osmo-trx-uhd`, plus the patch above. |

The host package of libosmocore is 1.5.1.229 (`pkg-config` reports `1.5.1.229-a16b`). That is too old for this set. `scripts/build.sh` builds the pins in `scripts/versions.env` into the repo prefix. `scripts/env.sh` points the processes at that prefix. `scripts/fetch.sh` retrieves the trees.

Link UHD 4.9 from `/usr` (`/usr/lib/libuhd.so.4.9.0`). Do not link the stray UHD 4.1 in `/usr/local` (`/usr/local/lib/libuhd.so.4.1.0`). When unset, `scripts/env.sh` points `UHD_MODULE_PATH` at `/opt1/exp/ant/SoapyUHD/build/libsoapySupport.so` and `SOAPY_SDR_PLUGIN_PATH` at `/opt1/exp/ant/tachyon-prerelease/host/soapy/build`.

## What starts, and what does not transmit

`scripts/run-stack.sh` does not SSH, and it does not call `scripts/e310-session.sh` or `scripts/fusby-session.sh`. With no arguments it is `--check`: it reports missing configs, binaries, and plugins, prints the process order, and exits 0. It does not start processes.

`--up` starts the software stack only when `CONFIRM_RADIO=yes`. It still does not load the giggle modules. osmo-trx starts last and opens the device named in `configs/osmo-trx.cfg`. If a radio session is already up, that open is what puts samples on the air, so `--up` is not a dry run. `--radio` is accepted and ignored.

`scripts/stop-stack.sh` stops the processes. The lab channel has to be confirmed empty before anyone transmits. That ARFCN is in [RADIO.md](RADIO.md). The human order is [BRINGUP.md](BRINGUP.md).

On the E310, the session programs the AD9361 over SSH before `giggle_gem_bridge` loads. That session is `scripts/e310-session.sh`. The USB session is `scripts/fusby-session.sh`. Why later osmo-trx tune and gain calls do not move the E310 is in [RADIO.md](RADIO.md).

## Tree

| Path | Contents |
|---|---|
| `patches/osmo-trx/0001-uhd-soapytachyon.patch` | `TACHYON` device type, matched before the Ettus E310 entry. |
| `scripts/versions.env` | Pinned component tags. |
| `scripts/fetch.sh` | Fetch those trees. |
| `scripts/build.sh` | Build them into the repo prefix. |
| `scripts/env.sh` | Prefix and library path for the processes. |
| `scripts/e310-session.sh` | E310 RF setup, then the giggle session. |
| `scripts/fusby-session.sh` | Fusby USB session. |
| `scripts/run-stack.sh` | `--check` by default. `--up` starts processes and does not load the radio session. |
| `scripts/stop-stack.sh` | Stop them. |
| `configs/osmo-trx.cfg` | TRX. Device args are also in `configs/device-args-e310.txt` and `configs/device-args-fusby.txt`. |
| `configs/osmo-bts.cfg` | BTS. |
| `configs/osmo-stp.cfg` | STP. |
| `configs/osmo-hlr.cfg` | HLR. |
| `configs/osmo-mgw.cfg` | Media gateway. |
| `configs/osmo-msc.cfg` | MSC. |
| `configs/osmo-bsc.cfg` | BSC. |
| `tests/` | Host-side checks. `tests/gsm.py` checks the rate and the device-arg subset. |
| `docs/RADIO.md` | Radio contract. |
| `docs/ARCHITECTURE.md` | This file. |
