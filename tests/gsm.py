"""GSM rate helpers and Tachyon osmo-trx device-arg checks."""

GSM_SYMBOL_RATE_NUM = 1625000
GSM_SYMBOL_RATE_DEN = 6

_REQUIRED = (
    ("type", "soapy"),
    ("rate", "3250000"),
    ("tx_time", "timed"),
    ("tx_scale", "1.0"),
    ("format", "cs12"),
    ("time_units", "ticks"),
    ("eob_deactivate", "0"),
    ("synth_burst_ack", "1"),
)
_REQUIRED_MAP = dict(_REQUIRED)


def gsm_symbol_rate():
    return GSM_SYMBOL_RATE_NUM / GSM_SYMBOL_RATE_DEN


def sample_rate_hz(sps=4):
    return round(sps * GSM_SYMBOL_RATE_NUM / GSM_SYMBOL_RATE_DEN)


# AD9361 device rate. 3 * GSMRATE * 4 = 3250000 exactly, above the FIR edge.
DEVICE_RATE_HZ = 3250000
RESAMPLE_NUM = 3
RESAMPLE_DEN = 1


def device_rate_hz():
    return DEVICE_RATE_HZ


# Tachyon refuses a 4/1 split because the AD9361 has one clock.
def same_clock(tx_sps, rx_sps):
    return tx_sps == rx_sps == 4


def dcs1800(arfcn):
    if arfcn < 512 or arfcn > 885:
        raise ValueError("DCS1800 ARFCN out of range: %s" % arfcn)
    uplink_hz = 1710200000 + 200000 * (arfcn - 512)
    downlink_hz = uplink_hz + 95_000_000
    return downlink_hz, uplink_hz


def _arg_pairs(text):
    if text is None:
        return
    for raw_line in str(text).splitlines():
        line = raw_line.split("#", 1)[0]
        for chunk in line.split(","):
            for part in chunk.split():
                if "=" not in part:
                    continue
                key, value = part.split("=", 1)
                key = key.strip()
                value = value.strip()
                if key:
                    yield key, value


def device_args_rate(text):
    for key, value in _arg_pairs(text):
        if key == "rate":
            if value.isdigit():
                return int(value)
            return None
    return None


def assert_tachyon_args(text):
    if not isinstance(text, str) or not text.strip():
        raise ValueError("device args are empty")
    if "tx_scale=3.55" in text or "mtu" in text or "9000" in text:
        raise ValueError("forbidden tx_scale=3.55, mtu, or 9000 in device args")
    found = {}
    for key, value in _arg_pairs(text):
        expected = _REQUIRED_MAP.get(key)
        if expected is not None and value != expected:
            raise ValueError("wrong %s=%s" % (key, value))
        found[key] = value
    missing = [key for key, expected in _REQUIRED if found.get(key) != expected]
    if missing:
        raise ValueError("missing or wrong device args: %s" % ", ".join(missing))
