# osmocom-tachyon

Osmocom GSM (`osmo-bts-trx`, `osmo-trx-uhd`) on a Tachyon radio. The osmo-trx patch makes UHD talk to SoapyTachyon. The three commands below do not transmit.

```
python3 -m unittest discover -s tests -v
scripts/run-stack.sh --check
scripts/e310-session.sh --check
```

## Radio path

osmo-bts-trx → osmo-trx-uhd → UHD 4.9 →
SoapyUHD (r4d10n/SoapyUHD, branch antsdr-timing) →
SoapyTachyon → ANTSDR E310 (driver=tachyon_eth) or
Pluto fusby (driver=tachyon_usb).

## Sample rate

The AD9361 runs at 3250000 Hz with tx-sps 4 and rx-sps 4. osmo-trx resamples 3:1 onto the GSM symbol clock. The patch is `patches/osmo-trx/0001-uhd-soapytachyon.patch` against osmo-trx 1.8.0.

## E310 session

The E310 session programs the AD9361 before the RX bridge loads, because the bridge holds the Ethernet transmitter. osmo-trx does not retune during that session. Details: [docs/RADIO.md](docs/RADIO.md).

## Channel

Default channel is GSM1800 ARFCN 824, DL 1867.6 MHz, UL 1772.6 MHz, PLMN 001/01, TX attenuation 50 dB.

Transmitting is `scripts/e310-session.sh --up` after `CONFIRM_RADIO=yes`, then `scripts/run-stack.sh --up`. Neither is the default.

## Build

```
make fetch && make build
```

The prefix is `./prefix`. System libosmocore is not used. Component tags are in `scripts/versions.env`.

## Docs

- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)
- [docs/RADIO.md](docs/RADIO.md)
- [docs/BRINGUP.md](docs/BRINGUP.md)
- [AGENTS.md](AGENTS.md)

## Host libraries

The host UHD must be 4.9 from `/usr`. `UHD_MODULE_PATH` and `SOAPY_SDR_PLUGIN_PATH` defaults are in `scripts/env.sh`.

## License

SPDX-License-Identifier: AGPL-3.0-or-later

This repo's own files are AGPL-3.0-or-later because the osmo-trx patch is a derivative of osmo-trx (AGPL-3.0). Upstream components keep their own licenses.
