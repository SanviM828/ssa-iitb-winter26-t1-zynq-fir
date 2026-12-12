<!-- SPDX-License-Identifier: CC-BY-4.0 -->

# T-1 FIR Accelerator: Kernel Definition

This document defines the computation performed by the T-1 FIR accelerator: the filter equation, number formats, accumulator width, and the test-vector sets used to verify the hardware, the C reference and the Python golden model. It is the numerical reference for [`fir_engine.md`](fir_engine.md), [`register_map.md`](register_map.md) and [`interface_compatibility.md`](interface_compatibility.md).

## 1. Function

A 16-tap fixed-point FIR filter, processed in independent blocks.

```
y[n] = saturate16( ( sum_{k=0..15} h[k] * x[n-k]  +  0x4000 ) >> 15 )     n = 0 .. N-1
x[m] = 0 for m < 0
```

## 2. Number Formats and Conventions

| Item | Format | Range |
|---|---|---|
| x[n] input sample | signed 16-bit integer | −32768 .. 32767 |
| h[k] coefficient, k = 0..15 | signed 16-bit, Q1.15 | −1.0 .. +0.999969 |
| y[n] output sample | signed 16-bit integer | −32768 .. 32767 |
| Block length N | 1 .. 256 (default 256) | |

- `+ 0x4000` followed by `>> 15` is **round-half-up**. `>>` is an **arithmetic** shift (floor for negative values).
- `saturate16` clamps to [−32768, +32767].
- **Tap order:** h[0] multiplies the newest sample x[n]; h[15] multiplies the oldest, x[n−15].
- **Blocks:** the filter state is cleared at the start of every block, so blocks are independent. The output length is N, with no tail flush. The first 15 outputs of a block are partial sums, because x[m] = 0 for m < 0.

## 3. Accumulator Width

The accelerator uses an **exact signed 36 bits accumulator**. The T-1 reference description states that the sum is held in 32 bits; the design deliberately uses a wider sum, because 32 bits cannot hold the worst case of a 16-term sum of 32-bit products.

| Case | Value |
|---|---|
| Largest magnitude: h = x = −32768 | 16 × (−32768)² = 2³⁴ = 17,179,869,184 |
| Most negative sum: h = −32768, x = 32767 | −17,179,344,896 |
| Signed range of 35 bits | −2³⁴ .. 2³⁴ − 1 (misses the maximum by one LSB) |
| Signed range of 36 bits | −2³⁵ .. 2³⁵ − 1 (holds the maximum plus the 0x4000 rounding constant) |

**Worked example.** With h = x = 32767 for all taps, the true sum is 17,178,820,624. A 32-bit wrapping register would hold −1,048,560 and produce y ≈ −32 instead of the correct saturated +32767. With a 32-bit wrapping accumulator the saturation vector set could therefore never pass.

**Consequences**

- The Python golden model and the C software reference (`int64_t`) compute the exact sum, so all three implementations agree bit for bit.
- A 36-bit accumulator costs nothing extra in hardware (a DSP48E1 has a 48-bit accumulator).
- Results are identical to a 32-bit accumulator whenever the exact sum fits in 32 bits, for example for any coefficient set with Σ|h| ≤ 65535. They differ only for large coefficients combined with full-scale input.
- The deviation from the reference wording is recorded in [`interface_compatibility.md`](interface_compatibility.md), item D1.

## 4. Test Vector Sets

The test-vector sets are generated using `scripts/gen_vectors.py`. They are used to verify the numerical correctness of the FIR kernel across boundary conditions, arithmetic corner cases, variable block lengths and randomly generated inputs.

The test vectors are shared by the Python golden model, C reference implementation and RTL verification environment to ensure that all implementations produce identical results.

In these test sets:
- Maximum positive input (+max) = 32767.
- Maximum negative input (-max) = -32768.
- Coefficients are represented as signed 16-bit Q1.15 values.
- Each block is processed independently, with filter history cleared at the beginning of the block.

### Test Set Description

| Test Set | Number of Blocks | Verification Objective |
|---|---:|---|
| `zeros` | 2 | Verify that zero-valued inputs produce zero outputs and that zero-valued coefficients produce zero outputs. |
| `impulse` | 3 | Verify the FIR impulse response, coefficient ordering and behaviour for impulses placed at different positions within a block (p = 0, 100 and 255). |
| `satmax` | 4 | Verify positive and negative output saturation using maximum-magnitude input samples and coefficients. Also verify partial accumulation at the beginning of a block. |
| `altmax` | 4 | Verify signed multiplication, cancellation, reinforcement and sign handling using alternating +max and -max input samples. |
| `rounding` | 1 | Verify the add-and-shift rounding operation and arithmetic right-shift behaviour using positive and negative boundary values. |
| `short_n` | 6 | Verify variable block lengths N = 1, 2, 15, 16, 17 and 255, including correct block initialisation and state reset. |
| `random_sim` | 100 | Verify correctness using randomly generated blocks. Even-numbered blocks use full-scale coefficients, while odd-numbered blocks use reduced-magnitude coefficients (|h[k]| ≤ 1024). |
| `random_board` | 1000 | Verify hardware correctness using 1000 randomly generated blocks. The test uses the shared xorshift32 PRNG with seed `0x5EED1000`; results are compared against the software reference using an FNV-1a checksum. |

### Test Vector File Format

The generated test vectors are stored as hexadecimal text files, with one 16-bit value per line. Each value is represented using four hexadecimal digits in two's-complement format.

| File | Contents |
|---|---|
| `<set>_coef.hex` | Filter coefficients, with 16 coefficients per block. |
| `<set>_in.hex` | Input samples, with 256 words per block. Positions beyond the configured block length N are zero-padded. |
| `<set>_exp.hex` | Expected output samples, with 256 words per block. Positions beyond N are zero-padded. |
| `<set>_n.hex` | Configured block length N for each block. |

The vector files use a format compatible with Verilog `$readmemh`, allowing the same test data to be used by the RTL testbench and software verification environment.

### 4.1 Rounding Test Set

The rounding test uses a single block of N = 11 samples.

The coefficient configuration is:

- h[0] = 1 (raw signed integer value, corresponding to one Q1.15 LSB).
- h[1] through h[15] = 0.

Since only the first coefficient is non-zero, the accumulator for each output sample is:

\[
acc[n] = x[n] \times 1 = x[n]
\]

The expected output is therefore:

\[
y[n] = \operatorname{saturate16}
\left(
(acc[n] + 0x4000) \mathbin{\text{>>>}} 15
\right)
\]

The following input values exercise positive and negative rounding boundaries, zero, small-magnitude values and full-scale input values.

| Input x[n] | 16383 | 16384 | 16385 | -16383 | -16384 | -16385 | 0 | 1 | -1 | 32767 | -32768 |
|---|---|---|---|---|---|---|---|---|---|---|---|
| Expected y[n] | 0 | 1 | 1 | 0 | 0 | -1 | 0 | 0 | 0 | 1 | -1 |

### Rounding Behaviour

The operation adds `0x4000` (half of one Q1.15 scaling unit) to the accumulator before performing an arithmetic right shift by 15 bits.

This operation implements the specified add-and-shift rounding convention:

- Positive values at the half-way boundary round towards the next larger integer.
- Negative values follow arithmetic right-shift semantics, which round towards negative infinity after the addition.
- Values outside the signed 16-bit output range are saturated to [-32768, 32767].

For example:

- `16384 + 0x4000 = 32768`; shifting right by 15 gives `1`.
- `-16384 + 0x4000 = 0`; shifting right by 15 gives `0`.
- `-16385 + 0x4000 = -1`; arithmetic shifting right by 15 gives `-1`.

The negative boundary cases distinguish arithmetic right shifting from truncation towards zero.

## 5. Expected Hardware Behaviour

| Architecture | Compute time (N = 256) | DSP48E1 |
|---|---|---|
| 16-multiplier pipelined (baseline) | about N + pipeline depth, roughly 266–275 clocks (about 2.7 µs at 100 MHz) | 16 |
| Sequential, one multiplier | about N × 16 clocks | 1 |

These are predictions recorded before implementation and will be compared with the `CYCLES` counter readings and the Vivado reports. A 16-multiplier design needs 16 DSP48E1 slices, which is within the capacity of Zynq-7000 devices (for example 80 on a Zynq-7010 and 220 on a Zynq-7020). The architecture is described in [`fir_engine.md`](fir_engine.md).
