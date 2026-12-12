import os
import random
import sys

sys.path.insert(0, os.path.dirname(__file__))
import golden_fir as g
import gen_vectors as gv

MAXP, MINP = 32767, -32768
fails = []
def check(cond, msg):
    if not cond:
        fails.append(msg)
        print("  FAIL:", msg)


def raises(fn, exc, *a, **kw):
    try:
        fn(*a, **kw)
    except exc:
        return True
    except Exception:
        return False
    return False


def signed_bits(v):
    return (v.bit_length() if v >= 0 else (~v).bit_length()) + 1

good_h, good_x = [1] * 16, [1] * 4
models = [("fir_block", g.fir_block), ("fir_block_acc", g.fir_block_acc)]
if g.have_numpy():
    models.append(("fir_block_numpy", g.fir_block_numpy))
for name, fn in models:
    check(raises(fn, ValueError, [1] * 15, good_x), f"{name}: 15 coefficients rejected")
    check(raises(fn, ValueError, [1] * 17, good_x), f"{name}: 17 coefficients rejected")
    check(raises(fn, ValueError, good_h, []), f"{name}: empty block rejected")
    check(raises(fn, ValueError, good_h, [0] * 257), f"{name}: 257 samples rejected")
    check(raises(fn, ValueError, [32768] + [0] * 15, good_x), f"{name}: coefficient 32768 rejected")
    check(raises(fn, ValueError, good_h, [-32769]), f"{name}: sample -32769 rejected")
    check(raises(fn, TypeError, good_h, [1.5]), f"{name}: float sample rejected")
    check(raises(fn, TypeError, good_h, [True]), f"{name}: bool sample rejected")
    check(fn(good_h, [0] * 256) == [0] * 256, f"{name}: N = 256 accepted")
    check(fn(good_h, [5]) is not None, f"{name}: N = 1 accepted")
for bad in (0, -1, 2.5, "36", None, True):
    check(raises(g.fir_block_acc, ValueError, good_h, good_x, bad), f"fir_block_acc: bits={bad!r} rejected")

rnd = random.Random(20260112)
EDGE_N = [1, 2, 15, 16, 17, 255, 256]

def pick(kind):
    if kind == 0:
        return rnd.randint(-32768, 32767)
    if kind == 1:
        return rnd.choice((MINP, MAXP))
    if kind == 2:
        return rnd.randint(-1024, 1024)
    return 0

cases = 1500
for i in range(cases):
    n = rnd.choice(EDGE_N) if i % 2 == 0 else rnd.randint(1, 256)
    hk, xk = rnd.randrange(4), rnd.randrange(3)
    h = [pick(hk) for _ in range(16)]
    x = [pick(xk) for _ in range(n)]
    ref = g.fir_block(h, x)
    if ref != g.fir_block_acc(h, x, 36):
        check(False, f"random case {i}: 36-bit wrapping model differs from exact model")
        break
    if g.have_numpy() and ref != g.fir_block_numpy(h, x):
        check(False, f"random case {i}: numpy convolution differs from exact model")
        break
print(f"randomized cross-check: {cases} cases" + ("" if g.have_numpy() else " (numpy not installed: convolution check skipped)"))

for h0 in range(-32768, 32768):
    y0 = g.fir_block([h0] + [0] * 15, [MAXP])[0]
    expect = h0 + (16384 - h0) // 32768
    if y0 != expect:
        check(False, f"impulse formula fails at h={h0}: {y0} != {expect}")
        break
    exact = -16383 <= h0 <= 16384
    if (y0 == h0) != exact:
        check(False, f"impulse exactness range wrong at h={h0}")
        break

corner = g.fir_block([MINP] * 16, [MINP] * 16)
check(corner[-1] == MAXP, "2^34 corner saturates to +32767")
acc_max, acc_min = 16 * MINP * MINP, 16 * MINP * MAXP
check(acc_max == 2 ** 34 and acc_min == -17179344896, "worst-case sums as documented")
check(max(signed_bits(acc_max), signed_bits(acc_min)) == 36, "sum needs exactly 36 bits")
check(signed_bits(acc_max + g.ROUND) == 36, "rounding stage needs exactly 36 bits")
check(signed_bits((acc_max + g.ROUND) >> g.SHIFT) == 21, "shifted value needs exactly 21 bits")
check(signed_bits((acc_min + g.ROUND) >> g.SHIFT) <= 21, "shifted minimum fits 21 bits")

sets = gv.build_sets()
ns, outs, hs, ties_neg, ties_pos = set(), set(), set(), 0, 0
zero_coef_block = False
for blocks in sets.values():
    for h, x in blocks:
        ns.add(len(x))
        hs.update(h)
        zero_coef_block |= all(v == 0 for v in h)
        y = g.fir_block(h, x)
        outs.update(y)
        for n in range(len(x)):
            acc = sum(h[k] * x[n - k] for k in range(16) if n - k >= 0)
            if acc % 32768 == 16384:
                ties_neg += acc < 0
                ties_pos += acc > 0
for n in (1, 2, 15, 16, 256):
    check(n in ns, f"vector sets contain a block with N = {n}")
check(MAXP in outs and MINP in outs, "positive and negative saturation both occur")
check(MAXP in hs and MINP in hs, "maximum and minimum coefficients both occur")
check(zero_coef_block, "a zero-coefficient block exists")
check(ties_neg >= 3 and ties_pos >= 3, f"negative ({ties_neg}) and positive ({ties_pos}) exact ties occur")

if fails:
    print(f"{len(fails)} golden-model test(s) FAILED")
    sys.exit(1)
print("golden model tests: ALL PASS (validation, randomized cross-check, impulse formula, stage widths, coverage)")
