import numbers

NTAPS = 16
N_MAX = 256
ROUND = 0x4000
SHIFT = 15
Y_MAX = 32767
Y_MIN = -32768
ACC_BITS = 36         
SHIFTED_BITS = 21    

def _check_s16(v, what):
    if isinstance(v, bool) or not isinstance(v, numbers.Integral):
        raise TypeError(f"{what} must be an integer, got {type(v).__name__}: {v!r}")
    if not -32768 <= v <= 32767:
        raise ValueError(f"{what} out of int16 range: {v}")

def validate(h, x):
    if len(h) != NTAPS:
        raise ValueError("need exactly 16 coefficients")
    if not 1 <= len(x) <= N_MAX:
        raise ValueError("block length must be 1..256")
    for v in h:
        _check_s16(v, "coefficient")
    for v in x:
        _check_s16(v, "sample")

def _check_bits(bits):
    if isinstance(bits, bool) or not isinstance(bits, numbers.Integral) or bits < 1:
        raise ValueError(f"accumulator width must be a positive integer, got {bits!r}")

def _fits(v, bits):
    return -(1 << (bits - 1)) <= v < (1 << (bits - 1))

def sat16(v):
    return max(Y_MIN, min(Y_MAX, v))

def fir_block(h, x):
    validate(h, x)
    y = []
    for n in range(len(x)):
        acc = 0
        for k in range(NTAPS):
            if n - k >= 0:
                acc += h[k] * x[n - k]
        if not _fits(acc, ACC_BITS):
            raise OverflowError(f"sum of products does not fit {ACC_BITS} bits: {acc}")
        rounded = acc + ROUND
        if not _fits(rounded, ACC_BITS):
            raise OverflowError(f"rounding stage does not fit {ACC_BITS} bits: {rounded}")
        shifted = rounded >> SHIFT                    # >> on int is arithmetic (floor)
        if not _fits(shifted, SHIFTED_BITS):
            raise OverflowError(f"shifted value does not fit {SHIFTED_BITS} bits: {shifted}")
        y.append(sat16(shifted))
    return y

def wrap(v, bits):
    m = 1 << bits
    v &= m - 1
    return v - m if v >> (bits - 1) else v

def fir_block_acc(h, x, bits=ACC_BITS):
    validate(h, x)
    _check_bits(bits)
    y = []
    for n in range(len(x)):
        acc = 0
        for k in range(NTAPS):
            if n - k >= 0:
                acc = wrap(acc + h[k] * x[n - k], bits)
        y.append(sat16(wrap(acc + ROUND, bits) >> SHIFT))
    return y

def fir_block_numpy(h, x):
    import numpy as np
    validate(h, x)
    full = np.convolve(np.array(x, dtype=np.int64), np.array(h, dtype=np.int64))[: len(x)]
    out = np.clip((full + ROUND) >> SHIFT, Y_MIN, Y_MAX)
    return [int(v) for v in out]

def have_numpy():
    try:
        import numpy  # noqa: F401
        return True
    except ImportError:
        return False

class XorShift32:

    def __init__(self, seed):
        self.s = (seed & 0xFFFFFFFF) or 1

    def next(self):
        s = self.s
        s ^= (s << 13) & 0xFFFFFFFF
        s ^= s >> 17
        s ^= (s << 5) & 0xFFFFFFFF
        self.s = s
        return s

    def s16(self):
        v = (self.next() >> 16) & 0xFFFF
        return v - 65536 if v & 0x8000 else v

    def small(self, lim):          # uniform-ish in [-lim, +lim]
        return (self.next() >> 8) % (2 * lim + 1) - lim


def random_block(rng, i):
    if i % 2 == 0:
        h = [rng.s16() for _ in range(NTAPS)]
    else:
        h = [rng.small(1024) for _ in range(NTAPS)]
    x = [rng.s16() for _ in range(N_MAX)]
    return h, x

def checksum(blocks_y):
    """FNV-1a 32-bit over all outputs as little-endian int16 bytes."""
    hsh = 0x811C9DC5
    for y in blocks_y:
        for v in y:
            for b in (v & 0xFF, (v >> 8) & 0xFF):
                hsh ^= b
                hsh = (hsh * 0x01000193) & 0xFFFFFFFF
    return hsh

if __name__ == "__main__":
    h = [1000 * (k + 1) * (-1) ** k for k in range(NTAPS)]
    x = [32767] + [0] * 15
    print(fir_block(h, x))
