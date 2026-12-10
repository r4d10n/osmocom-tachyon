import unittest
from fractions import Fraction
from pathlib import Path

from tests.gsm import (
    GSM_SYMBOL_RATE_DEN,
    GSM_SYMBOL_RATE_NUM,
    assert_tachyon_args,
    dcs1800,
    DEVICE_RATE_HZ,
    RESAMPLE_DEN,
    RESAMPLE_NUM,
    device_args_rate,
    device_rate_hz,
    gsm_symbol_rate,
    sample_rate_hz,
    same_clock,
)

ROOT = Path("/opt1/exp/ant/osmocom-tachyon")

_GOOD_ARGS = (
    "type=soapy,driver=tachyon_eth,rate=3250000,tx_time=timed,tx_scale=1.0,"
    "format=cs12,time_units=ticks,eob_deactivate=0,synth_burst_ack=1"
)


class GsmTests(unittest.TestCase):
    def test_symbol_rate_is_exact_float_fraction(self):
        self.assertEqual(GSM_SYMBOL_RATE_NUM, 1625000)
        self.assertEqual(GSM_SYMBOL_RATE_DEN, 6)
        rate = gsm_symbol_rate()
        self.assertIs(type(rate), float)
        self.assertEqual(rate, GSM_SYMBOL_RATE_NUM / GSM_SYMBOL_RATE_DEN)

    def test_sample_rate_sps4_and_sps1(self):
        self.assertEqual(sample_rate_hz(4), 1083333)
        self.assertEqual(sample_rate_hz(), 1083333)
        self.assertEqual(sample_rate_hz(1), 270833)
        self.assertIs(type(sample_rate_hz(4)), int)
        self.assertIs(type(sample_rate_hz(1)), int)

    def test_arfcn_824_exact(self):
        self.assertEqual(dcs1800(824), (1_867_600_000, 1_772_600_000))

    def test_arfcn_512(self):
        downlink_hz, uplink_hz = dcs1800(512)
        self.assertEqual(uplink_hz, 1710200000)
        self.assertEqual(downlink_hz, 1805200000)

    def test_arfcn_885_in_range_511_and_886_raise(self):
        downlink_hz, uplink_hz = dcs1800(885)
        self.assertEqual(uplink_hz, 1710200000 + 200000 * (885 - 512))
        self.assertEqual(downlink_hz, uplink_hz + 95_000_000)
        for arfcn in (511, 886):
            with self.assertRaises(ValueError):
                dcs1800(arfcn)

    def test_device_rate_is_exact_triple_of_gsm_4sps(self):
        gsm4 = 4 * Fraction(GSM_SYMBOL_RATE_NUM, GSM_SYMBOL_RATE_DEN)
        self.assertEqual(device_rate_hz(), DEVICE_RATE_HZ)
        self.assertEqual(DEVICE_RATE_HZ, 3250000)
        self.assertEqual(RESAMPLE_NUM, 3)
        self.assertEqual(RESAMPLE_DEN, 1)
        self.assertEqual(Fraction(DEVICE_RATE_HZ) / RESAMPLE_NUM, gsm4)
        self.assertGreater(DEVICE_RATE_HZ, 2083334)

    def test_sample_rate_fractional_error(self):
        ideal = 4 * Fraction(GSM_SYMBOL_RATE_NUM, GSM_SYMBOL_RATE_DEN)
        actual = 1083333
        self.assertEqual(sample_rate_hz(4), actual)
        fractional_error = abs(Fraction(actual) - ideal) / ideal
        self.assertLess(fractional_error, Fraction("0.5e-6"))

    def test_sps_4_over_1_needs_two_rates_and_same_clock(self):
        self.assertEqual((sample_rate_hz(4), sample_rate_hz(1)), (1083333, 270833))
        self.assertNotEqual(sample_rate_hz(4), sample_rate_hz(1))
        self.assertTrue(same_clock(4, 4))
        self.assertFalse(same_clock(4, 1))
        self.assertFalse(same_clock(1, 4))
        self.assertFalse(same_clock(1, 1))
        self.assertFalse(same_clock(2, 2))

    def test_device_args_rate(self):
        self.assertEqual(device_args_rate(_GOOD_ARGS), 3250000)
        self.assertEqual(device_args_rate("foo=1, rate=270833"), 270833)
        self.assertIsNone(device_args_rate("type=soapy,format=cs12"))
        self.assertIsNone(device_args_rate(""))
        self.assertIsNone(device_args_rate(None))

    def test_assert_tachyon_args_contract(self):
        assert_tachyon_args(_GOOD_ARGS)
        bad = (
            _GOOD_ARGS.replace("rate=3250000", "rate=270833"),
            _GOOD_ARGS.replace("tx_time=timed", "tx_time=immediate"),
            _GOOD_ARGS.replace("tx_scale=1.0", "tx_scale=3.55"),
            _GOOD_ARGS.replace("format=cs12", "format=cs16"),
            _GOOD_ARGS + ",mtu=1500",
            _GOOD_ARGS + ",packet=9000",
            "type=soapy,rate=3250000",
            "",
        )
        for text in bad:
            with self.assertRaises(ValueError):
                assert_tachyon_args(text)

    def test_device_args_e310_file(self):
        self._assert_args_file("device-args-e310.txt")

    def test_device_args_fusby_file(self):
        self._assert_args_file("device-args-fusby.txt")

    def test_osmo_trx_patch_markers(self):
        path = ROOT / "patches" / "osmo-trx" / "0001-uhd-soapytachyon.patch"
        if not path.is_file():
            self.skipTest("osmo-trx patch not written yet")
        text = path.read_text(encoding="utf-8", errors="replace")
        for needle in ("TACHYON", "tachyon_eth", "ANTSDR E310", "tachyon_timing_offset"):
            self.assertIn(needle, text)
        self.assertIn("3250000", text)
        self.assertIn("RESAMP_TACHYON", text)

    def _assert_args_file(self, name):
        path = ROOT / "configs" / name
        if not path.is_file():
            self.skipTest("%s not written yet" % name)
        assert_tachyon_args(path.read_text(encoding="utf-8", errors="replace"))


if __name__ == "__main__":
    unittest.main()
