# Radio contract

Rates, gain, timing, and the settings that do not reach the E310 after the bridge loads. The process list and the path from osmo-bts to the board are in [ARCHITECTURE.md](ARCHITECTURE.md).

## One clock, 4 and 4

The AD9361 has one baseband clock for TX and RX. This port runs `tx-sps` 4 and `rx-sps` 4, both directions at the same integer sample rate. It does not use osmo-trx's historical 4/1 mode.

GSM symbol rate is `GSMRATE = 1625000/6` Hz, which is 270833.333… Hz. At 4 samples per symbol the ideal rate is 1083333.333… Hz. The AD9361 `sampling_frequency` attribute is an integer, so the on-air rate is `llround` of that value: 1083333 Hz. That is 1/3 Hz low, about 0.31 ppm slow versus ideal GSM. TX and RX share it. The phone tracks the downlink.

osmo-trx must request exactly `1083333.0`, not the unrounded `GSMRATE * 4`. The patch does that with `llround(GSMRATE * tx_sps)`. With `control=none` and `rate=1083333`, SoapyTachyon keeps that rate and rejects any other request. The check is exact equality (`==` on the parsed double), with no tolerance. 1083333 is an integer below 2^53, so `1083333.0` matches the `rate=` value. 1083333.333… does not.

On the E310, `scripts/e310-session.sh` programs this integer with `ad9361_set_bb_rate` (`/root/ad9361_rate`). A direct `sampling_frequency` write is rejected below about 2.083 MS/s, because the converter needs its FIR there. The attribute that results is still an integer. The session accepts a readback within 1 Hz of 1083333. That tolerance is only the session's readback check. It does not loosen the Soapy equality check.

The `TACHYON` device type that stops osmo-trx from calling `set_master_clock_rate(26e6)` is in [ARCHITECTURE.md](ARCHITECTURE.md). The patch is `patches/osmo-trx/0001-uhd-soapytachyon.patch`.

## What control=none does not do

`session=external` is paired with `control=none`. SoapyTachyon rejects `session=external` if control is still `iio`.

On the E310 the data path is `giggle_gem_mux` (TX) and `giggle_gem_bridge` (RX). The mux leaves SSH up. The bridge takes the GEM transmitter. While the bridge is loaded the board sends nothing: no SSH, no ARP, no iio.

Sample rate, LO, bandwidth, and gain are programmed over SSH before the bridge loads. That is `scripts/e310-session.sh`. After that, SoapyTachyon has no iio handle. osmo-trx `set_tx_freq` and `set_tx_gain` do not retune the board:

- If no stream is active, the call writes a host-side cache and returns.
- If a stream is active, SoapyTachyon throws `RF control cannot change while a stream is active`.

Live BSC power control does not move the E310 attenuator during a session. The session script is what actually tunes.

Fusby is different. With `driver=tachyon_usb` and `control=none`, the USB gadget still accepts rate, frequency, and gain, so osmo-trx's own calls do reach the Pluto. That session is `scripts/fusby-session.sh`.

## Arguments this path sets

`eob_deactivate` and `synth_burst_ack` are SoapyUHD knobs. SoapyUHD strips both before the kwargs reach SoapyTachyon. `tests/gsm.py` requires `type`, `rate`, `tx_time`, `tx_scale`, `format`, `time_units`, `eob_deactivate`, and `synth_burst_ack` in both `configs/device-args-e310.txt` and `configs/device-args-fusby.txt`.

The E310 `dev-args` line in `configs/osmo-trx.cfg` is the same text as `configs/device-args-e310.txt`. It sets the E310 value of each row below (`driver=tachyon_eth`), and also the transport keys on that line (`hostname`, `header_mode=raw_eth`, `iface=enp2s0`, `data_port`, `num_channels=1`, and the TX pacer options). Read the line for the full string.

`configs/device-args-fusby.txt` sets `driver=tachyon_usb`, `control=none`, `format=cs12`, `time_units=ticks`, `rate=1083333`, `tx_time=timed`, `tx_scale=1.0`, `num_channels=1`, and the two SoapyUHD knobs. It does not set `session`, `timestamp_every`, or `tx_pace`. `timestamp_every=400` and `session=external` are the Ethernet session. Under `control=none`, leaving `tx_pace` unset leaves pacing off.

| Argument | Value | Why |
|---|---|---|
| `type` | `soapy` | Selects the SoapyUHD module. |
| `driver` | `tachyon_eth` or `tachyon_usb` | Which board SoapyTachyon opens. |
| `control` | `none` | The E310 session owns RF. See above for fusby. |
| `session` | `external` | Required with `control=none` on the E310. |
| `rate` | `1083333` | The integer the AD9361 is already running. |
| `format` | `cs12` | Wire format for this port. Not `cs16`. |
| `time_units` | `ticks` | Timestamps are sample-clock ticks, not nanoseconds. |
| `timestamp_every` | `400` | CS12 frame size. See below. |
| `tx_time` | `timed` | Every osmo-trx packet carries a time. |
| `tx_pace` | `1` | Under `control=none`, `tx_pace=auto` leaves pacing off. |
| `tx_scale` | `1.0` | No extra digital gain. See below. |
| `eob_deactivate` | `0` | Do not tear the TX stream down at end of burst. |
| `synth_burst_ack` | `1` | Report a burst ack after the last sample is accepted. |

## Timed transmit and scale

osmo-trx `writeSamples()` stamps every packet (`has_time_spec`). Alignment is short: one end of burst, then a start of burst, then a continuous stream. After that it does not end the burst every timeslot. `eob_deactivate=0` keeps that stream up. `synth_burst_ack=1` supplies the ack osmo-trx waits for.

`tx_scale` stays `1.0`. osmo-trx already limits the sc16 amplitude to 0.3 of full scale. SoapyUHD (commit `122d803` or later) then rescales sc16 onto the CS12 full scale. SoapyTachyon reports native full scale 2048, 12-bit and LSB-aligned in the CS16 container, and the module multiplies by `2048/32768`. Do not reuse the LTE `tx_scale` of 3.55. O28-class images place the 12-bit samples in the DAC MSBs. Do not add a second digital scale on top of `tx_scale=1`.

## Clock and time

Clock source and time source are `internal` only. Any other name is rejected. There is no PPS pin on this path.

SoapyTachyon emulates PPS as the whole seconds of its counter, so UHD `set_time_unknown_pps` can complete. That edge is not a pin. `setHardwareTime("CMD")` is refused, warned once, and does not move the counter. Any other non-empty name except `PPS` is refused the same way.

osmo-trx does not set the clock. It reads `get_time_now` and starts the continuous stream 100 ms later.

## Timestamps, MTU, and the gateware id

`time_units=ticks` puts the sample clock on the wire as ticks. `timestamp_every=400` is 400 complex samples. CS12 is 3 bytes per complex sample, so the payload is 1200 bytes. The giggle header is 32 bytes (`GIGGLE_HDR_SIZE`). That frame stays under the 1500-byte Ethernet MTU.

Do not set the NIC MTU to 9000. Jumbo frames hang the E310 PHY until a physical power cycle.

The giggle image identifies itself at register `0x79120000`. On the board, `devmem 0x79120000` must read `0x47474C45` (`GGLE`). Any other value means the image is the wrong one. That read is an SSH to the board. The host runner does not do it.

## Gain

SoapyTachyon TX gain is 0 to 89.75. The AD9361 `hardwaregain` written for TX is `(gain - 89.75)` dB. A Soapy gain of 89.75 is 0 dB attenuation, which is full power. RX gain is −10 to 73 dB, and the RX path is manual.

The bench LTE cell used analog TX around −34 dB. A GSM BCCH stays on, so `scripts/e310-session.sh` defaults to 50 dB of TX attenuation (`TX_ATTEN_DB`) until a conducted measurement says otherwise. That is Soapy gain 39.75 and `hardwaregain` −50 dB. The same script defaults RX to 40 dB, manual (`RX_GAIN`). It applies both before the bridge loads. Later osmo-trx gain calls do not move the E310. See [What control=none does not do](#what-controlnone-does-not-do). Fusby does not pre-set this attenuation. osmo-trx's gain calls reach that radio.

## Bandwidth

The GSM carrier is 1.4e6 Hz on TX and on RX, the same idea as the osmo-trx LimeSDR path. The `TACHYON` path in the patch calls `set_tx_bandwidth(1.4e6)` and `set_rx_bandwidth(1.4e6)` after the streamers exist, and logs a notice if the call throws. The analog filter floor on this AD9361 path is 200 kHz. SoapyTachyon's bandwidth range is 200 kHz to 56 MHz.

On the E310 the session writes 1400000 Hz on TX and RX before the bridge loads. `ad9361_set_bb_rate` can replace that filter, so the session writes 1400000 Hz again after the rate helper, and does not load the bridge if that write fails. osmo-trx's later `setBandwidth` does not program the AD9361: with no stream active it updates a host-side cache, and with a stream active it throws. On fusby the bandwidth write reaches the gadget, as rate, frequency, and gain do.

## Group delay

The initial RX/TX group-delay offset is `8.9e-5` seconds. That is the osmo-trx LimeSDR figure for 4 samples per symbol: an external AD936x-class radio at 4/4, not a measurement of this E310. The patch stores `offset * rx_rate` as an integer timestamp. At 1083333 Hz the product is 96.4166… samples, so the stored offset is 96 samples.

The osmo-trx device argument `tachyon_timing_offset`, in seconds, overrides it when the value is finite and greater than or equal to zero. Any other value is ignored and `8.9e-5` stays. If the offset is wrong by more than a few dozen samples, a handset can still see the downlink and the uplink RACH will miss. Measure it later with a loopback. Do not treat `8.9e-5` as calibrated.

## One channel

The E310 can boot `1r1t` or `2r2t` from `uEnv.txt`. This port is one channel, `1r1t`. It is not a 2-TRX BTS.

## Lab channel

Use this only after the channel is confirmed empty. Transmitting is a separate, explicit step. `scripts/run-stack.sh` with no arguments does not start processes and does not key the radio. A live session is the E310 or fusby session script first, then `scripts/run-stack.sh --up` with `CONFIRM_RADIO=yes`. The order is in [BRINGUP.md](BRINGUP.md).

| Item | Value |
|---|---|
| Band | GSM1800 |
| ARFCN | 824 |
| Uplink | 1710.2 + 0.2×(824−512) = 1772.6 MHz |
| Downlink | uplink + 95 = 1867.6 MHz |
| PLMN | 001/01, matching the bench SIMs |

1772.6 / 1867.6 MHz sits on the block this bench previously measured free (LTE downlink 1867.5 MHz, uplink 1772.5 MHz). Check mode of `scripts/e310-session.sh` prints the same pair as 1772600000 Hz uplink and 1867600000 Hz downlink, with TX `hardwaregain` −50 dB and RX gain 40 dB. That mode does not SSH and does not key the radio. `--up` does, and only when `CONFIRM_RADIO=yes`.

The E310 session writes the uplink to `altvoltage0` and the downlink to `altvoltage1` before the bridge loads. `scripts/fusby-session.sh` does not. Its hold tool has one LO and writes the downlink, 1867600000 Hz, to both RX and TX. The uplink is not programmed there. osmo-trx can retune fusby afterwards. It cannot retune the E310 once the bridge is up.
