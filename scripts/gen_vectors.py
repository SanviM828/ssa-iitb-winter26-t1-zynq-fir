import os
import sys

sys.path.insert(0, os.path.dirname(__file__))
import golden_fir as g

OUT = os.path.join(os.path.dirname(__file__), "..", "vectors")
SEED_SIM = 0x5EED0001
SEED_BOARD = 0x5EED1000
N_SIM_BLOCKS = 100
N_BOARD_BLOCKS = 1000
MAXP, MINP = 32767, -32768
HAVE_NUMPY = g.have_numpy()

def hx(v):
    return f"{v & 0xFFFF:04x}"

def pad(v, n=g.N_MAX):
    return list(v) + [0] * (n - len(v))

def build_sets():
    sets = {}
    ramp = [1000 * (k + 1) * (-1) ** k for k in range(16)]   # |h| <= 16000 < 16384

    # 1. all zeros
    sets["zeros"] = [
        (ramp, [0] * 256),                                     # zero input -> zero output
        ([0] * 16, [g.XorShift32(7).s16() for _ in range(256)]),  # zero coefs -> zero output
    ]

    # 2. impulse: y[k] must equal h[k] (tap-order check). Impulse at 0, 100, 255.
    imp = []
    for pos in (0, 100, 255):
        x = [0] * 256
        x[pos] = MAXP
        imp.append((ramp, x))
    # Block 4: x[0] = 32767 is "almost 1.0", so y[k] is h[k] only while -16383 <= h[k] <= 16384.
    # With larger |h| the output is off by one LSB: h-1 for h >= 16385, h+1 for h <= -16384.
    big = [32767, -32768, 16384, 16385, -16383, -16384, 20000, -20000,
           0, 1, -1, 12345, -12345, 30000, -30000, 16000]
    x = [0] * 256
    x[0] = MAXP
    imp.append((big, x))
    sets["impulse"] = imp

    # 3. max constant input with max coefficients -> forces saturation both ways
    sets["satmax"] = [
        ([MAXP] * 16, [MAXP] * 256),
        ([MINP] * 16, [MINP] * 256),     
        ([MAXP] * 16, [MINP] * 256),
        ([MINP] * 16, [MAXP] * 256),
    ]

    # 4. alternating max/min input
    alt_a = [MAXP if i % 2 == 0 else MINP for i in range(256)]
    alt_b = [MINP if i % 2 == 0 else MAXP for i in range(256)]
    alt_h = [MAXP if k % 2 == 0 else MINP for k in range(16)]
    sets["altmax"] = [
        ([MAXP] * 16, alt_a),            # cancels -> near zero
        ([MAXP] * 16, alt_b),
        (alt_h, alt_a),                  # reinforces -> saturates positive
        (alt_h, alt_b),                  # reinforces -> saturates negative
    ]

    # 5. rounding / arithmetic-shift edge: h[0]=1 so acc = x[n]
    rx = [16383, 16384, 16385, -16383, -16384, -16385, 0, 1, -1, 32767, -32768]
    rounding = [1] + [0] * 15
    sets["rounding"] = [
        (rounding, rx),                                    # N = 11, acc = x
        ([3] + [0] * 15, [-16384, 16384, -16383, 16383]),  # acc = 3x, negative tie at -49152
        ([5] + [0] * 15, [-16384, 16384]),                 # acc = 5x, negative tie at -81920
    ]

    # 6. short blocks (N_SAMPLES register): state must restart at 0 each block
    rng = g.XorShift32(0xC0FFEE)
    shorts = []
    for n in (1, 2, 15, 16, 17, 255):
        h = [rng.small(8000) for _ in range(16)]
        x = [rng.s16() for _ in range(n)]
        shorts.append((h, x))
    sets["short_n"] = shorts

    # 7. one-hot taps with random data: each multiplier/tap alignment is exercised on its own,
    #    with the maximum (+32767) and the minimum (-32768) coefficient
    rng = g.XorShift32(0x0FE0F001)
    oh = []
    for val in (MAXP, MINP):
        for k in range(16):
            h = [0] * 16
            h[k] = val
            oh.append((h, [rng.s16() for _ in range(256)]))
    sets["onehot"] = oh

    # 8. extreme coefficients (every tap is +32767 or -32768), random and extreme data
    rng = g.XorShift32(0xE57E0001)
    ext = []
    for i in range(8):
        h = [MAXP if rng.next() & 1 else MINP for _ in range(16)]
        if i < 4:
            x = [rng.s16() for _ in range(256)]
        else:
            x = [MAXP if rng.next() & 1 else MINP for _ in range(256)]
        ext.append((h, x))
    sets["extreme_coef"] = ext

    # 9. random block lengths N = 1..256
    rng = g.XorShift32(0x5EED0002)
    rn = []
    for i in range(100):
        n = 1 + rng.next() % 256
        h, x = g.random_block(rng, i)
        rn.append((h, x[:n]))
    sets["random_n"] = rn

    # 10. 100 random 256-sample blocks for simulation
    rng = g.XorShift32(SEED_SIM)
    sets["random_sim"] = [g.random_block(rng, i) for i in range(N_SIM_BLOCKS)]
    return sets


def main():
    os.makedirs(OUT, exist_ok=True)
    sets = build_sets()
    manifest = []
    for name, blocks in sets.items():
        coefs, ins, exps, ns = [], [], [], []
        for h, x in blocks:
            y = g.fir_block(h, x)
            if HAVE_NUMPY:                       
                assert y == g.fir_block_numpy(h, x), f"numpy cross-check failed in {name}"
            coefs += [hx(v) for v in h]
            ins += [hx(v) for v in pad(x)]
            exps += [hx(v) for v in pad(y)]
            ns.append(hx(len(x)))
        for suffix, data in (("coef", coefs), ("in", ins), ("exp", exps), ("n", ns)):
            with open(os.path.join(OUT, f"{name}_{suffix}.hex"), "w") as f:
                f.write("\n".join(data) + "\n")
        manifest.append(f"{name} {len(blocks)}")

    with open(os.path.join(OUT, "manifest.txt"), "w") as f:
        f.write("\n".join(manifest) + "\n")

    ramp = [1000 * (k + 1) * (-1) ** k for k in range(16)]
    h4, x4 = sets["impulse"][3]
    y4 = g.fir_block(h4, x4)
    for k in range(16):
        assert y4[k] == h4[k] + (16384 - h4[k]) // 32768, (k, h4[k], y4[k])
    assert y4[2] == 16384 and y4[3] == 16384 and y4[0] == 32766 and y4[1] == -32767
    for (h, x), pos in zip(sets["impulse"][:3], (0, 100, 255)):
        y = g.fir_block(h, x)
        for k in range(16):
            if pos + k < 256:
                assert y[pos + k] == h[k], "impulse response != coefficients"
        assert all(v == 0 for i, v in enumerate(y) if not pos <= i < pos + 16)
    sat = [g.fir_block(h, x) for h, x in sets["satmax"]]
    assert sat[0][-1] == 32767 and sat[1][-1] == 32767
    assert sat[2][-1] == -32768 and sat[3][-1] == -32768
    assert sat[0][0] == 32766, "first output is the partial sum, not saturated"
    r = g.fir_block(*sets["rounding"][0])
    assert r[:11] == [0, 1, 1, 0, 0, -1, 0, 0, 0, 1, -1], r[:11]
    assert g.fir_block(*sets["rounding"][1]) == [-1, 2, -1, 1]     # ties-away would give -2 for the first
    assert g.fir_block(*sets["rounding"][2]) == [-2, 3]            # ties-away would give -3 for the first

   
    for name, blocks in sets.items():
        for h, x in blocks:
            exact = g.fir_block(h, x)
            for bits in (36, 40, 48):
                assert g.fir_block_acc(h, x, bits) == exact, (name, bits)
    corner = sets["satmax"][1]                                     # h = x = -32768 -> sum = 2^34
    assert g.fir_block_acc(*corner, 35) != g.fir_block(*corner), "35 bits should fail at the 2^34 corner"
    assert g.fir_block_acc(*corner, 32) != g.fir_block(*corner), "32 bits should fail"
    print("accumulator check: 36/40/48-bit match on all sets; 35- and 32-bit fail on the 2^34 corner")
    if not HAVE_NUMPY:
        print("note: numpy not installed, optional convolution cross-check skipped")
    assert any(v in (32767, -32768) for h, x in sets["random_sim"][0::2] for v in g.fir_block(h, x))
    assert not any(v in (32767, -32768) for h, x in sets["random_sim"][1::2] for v in g.fir_block(h, x))

    
    rng = g.XorShift32(SEED_BOARD)
    ys = []
    for i in range(N_BOARD_BLOCKS):
        h, x = g.random_block(rng, i)
        ys.append(g.fir_block(h, x))
    cs = g.checksum(ys)
    with open(os.path.join(OUT, "board_random.checksum"), "w") as f:
        f.write(f"{N_BOARD_BLOCKS} blocks seed 0x{SEED_BOARD:08X} fnv1a32 0x{cs:08X}\n")

    print(f"wrote {len(sets)} vector sets to vectors/  ({sum(len(b) for b in sets.values())} blocks)")
    print(f"board random checksum: 0x{cs:08X}")

if __name__ == "__main__":
    main()
