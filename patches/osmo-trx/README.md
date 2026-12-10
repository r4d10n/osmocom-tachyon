osmo-trx UHD patch for Tachyon/Soapy AD9361 radios (ANTSDR E310, Fusby, tachyon_eth, tachyon_usb).
Applies to tag 1.8.0: https://github.com/osmocom/osmo-trx
From inside src/osmo-trx:
patch -p1 < ../../patches/osmo-trx/0001-uhd-soapytachyon.patch
Adds enum TACHYON and one dev_param_map row: 1 channel, master clock 0 (set_master_clock_rate is not called), rate GSMRATE, offset 8.9e-5 s, "Tachyon/Soapy 4 SPS".
tx-sps and rx-sps must both be 4. Anything else logs "Tachyon AD9361 needs tx-sps 4 and rx-sps 4" and open fails. No 1 SPS or 4/1 entry; a missing map key still throws.
Both set_tx_rate and set_rx_rate are requested at std::llround(GSMRATE*4) = 1083333 Hz, then read back. Requested and actual rates are logged.
dev-args tachyon_timing_offset=<seconds> overrides 8.9e-5 when the value is finite and non-negative. Negative or non-finite values are logged and the default is kept.
Power map rows for GSM 850/900/1800/1900 use nom_uhd_tx_gain 89.75 (SoapyTachyon TX gain 0..89.75, 89.75 is 0 dB attenuation). Copied B200 power and RSSI figures are uncalibrated on the E310 so update_band_from_freq succeeds.
parse_dev_type matches tachyon_eth, tachyon_usb, ANTSDR E310, and Fusby to TACHYON with TX_WINDOW_FIXED. The Ettus E310 entry remains; std::map key order visits "ANTSDR E310" before "E310".
TACHYON takes the default set_channels branch (no "A:A" subdev) and does not run uhd_e3xx_version_chk. open() returns NORMAL, grouped with B200/E3XX/LIMESDR, not a resampler.
Full-scale TX amplitude stays on the USRP_TX_AMPL 0.3 path. Clock source is still set to internal, which SoapyTachyon accepts.
After the TX and RX streamers exist, TX and RX bandwidth are set to 1.4e6 on each channel. If set_tx_bandwidth or set_rx_bandwidth throws, the error is logged and open continues.
set_antennas() is unchanged. Empty tx-path and rx-path are skipped, so open succeeds. Configured names TX and RX match the only antennas SoapyTachyon lists.
Touches only Transceiver52M/device/uhd/UHDDevice.cpp and UHDDevice.h. Apply to a clean 1.8.0 tree.
