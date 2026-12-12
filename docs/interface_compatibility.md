<!-- SPDX-License-Identifier: CC-BY-4.0 -->

# T-1 FIR Accelerator: Hardware/Software Interface and Compatibility

This document defines the hardware/software interface of the T-1 FIR Accelerator. It describes the AXI4-Lite communication interface, data representation, register access conventions, block-processing behaviour and corresponding software driver operations.

It serves as the common compatibility specification for the Programmable Logic (PL) hardware implementation and the Vitis bare-metal software running on the Processing System (PS).

The interface definitions in this document are aligned with [`register_map.md`](register_map.md), while the FIR computation and numerical behaviour follow [`kernel_definition.md`](kernel_definition.md) and [`fir_engine.md`](fir_engine.md).

## 1. Compatibility Statement

The T-1 FIR Accelerator uses a custom memory-mapped register interface based on the **AMBA AXI4-Lite** protocol (Arm IHI 0022). The interface connects the Zynq Processing System (PS) to the FIR accelerator implemented in the Programmable Logic (PL).

The register layout follows the structure of the T-1 reference interface, with control and status registers at the beginning of the address window, coefficient registers at `0x010`, the input buffer at `0x400` and the output buffer at `0x800`.

The software driver provides functions for initialisation, coefficient configuration, input loading, computation control, completion polling and output retrieval. Its structure follows the standard interface pattern specified for the project. Since the accelerator uses a custom register map, a dedicated driver implementation is required.

The hardware/software interface incorporates the following design conventions:

- A 36-bit exact accumulator for the FIR datapath.
- A hardware-readable `CYCLES` register for computation-time measurement.
- Configurable block lengths from 1 to 256 samples.
- Dedicated input and output buffer address regions.
- Defined register access and write-strobe conventions.

The register definitions and driver operations are documented in the following sections. The RTL, driver and verification environment use the same register offsets, data formats and transaction sequence.

## 2. Interface Summary

| Item | Value |
|---|---|
| Bus | AXI4-Lite slave |
| Data width | 32 bits |
| Address width | 12 bits (4 KB address window) |
| Software access | 32-bit, word-aligned accesses |
| Base address | Assigned through the Vivado Address Editor; passed as a parameter to the driver |
| Clock | `ACLK` = `FCLK_CLK0`, target frequency 100 MHz |
| Register map | [`register_map.md`](register_map.md) |
| Response convention | `OKAY` for supported accesses within the accelerator address window |

The Processing System accesses the accelerator through memory-mapped register reads and writes. The software driver uses the assigned base address and register offsets to communicate with the hardware.

## 3. Data Representation

The accelerator uses signed fixed-point arithmetic. Input samples and filter coefficients are represented using 16-bit two's-complement values. Coefficients use the Q1.15 format, while output samples are stored as signed 16-bit values after rounding, scaling and saturation.

All samples and coefficients are transferred through 32-bit AXI4-Lite words, with the lower 16 bits carrying the actual data.

| Data | Format | In a 32-bit register or buffer word |
|---|---|---|
| Input sample x[n] | signed 16-bit two's complement | Bits [15:0] stored; write any upper bits (ignored); IN_BUF is write-only and reads return 0 |
| Coefficient h[k] | signed 16-bit **Q1.15** (value = integer / 32768) | Bits [15:0] stored; reads return sign-extended; the driver casts to `int16_t` |
| Output sample y[n] | signed 16-bit | OUT_BUF reads return it sign-extended; the driver casts to `int16_t` |

## 4. Data Ordering

The accelerator uses a consistent sample and coefficient ordering across the input buffer, FIR datapath and output buffer. The following conventions define how software-provided data maps to the hardware computation.

| Item | Rule |
|---|---|
| Sample n | IN_BUF at `0x400 + 4n`, n = 0..N−1, in time order (n = 0 is the oldest sample of the block) |
| Output n | OUT_BUF at `0x800 + 4n` |
| Coefficient k | COEF at `0x010 + 4k`; **h[0] multiplies the newest sample x[n], h[15] the oldest, x[n−15]** |
| Warm-up | The first 15 outputs of every block are partial sums (earlier samples are zero) |

## 5. Block Length and Buffer Behaviour

The accelerator processes input data in independent blocks of configurable length. Each block produces the same number of output samples as input samples, with the FIR history initialised to zero at the beginning of every block.

- N is set in N_SAMPLES (valid 1..256, default 256). Out-of-range writes are **silently rejected**, so the driver must read back.
- The filter state is cleared at every START; blocks are independent. The output length is N with no tail flush.
- To filter a longer stream, send overlapping blocks: re-send the last 15 samples, and discard the first 15 outputs.
- IN_BUF and OUT_BUF hold 256 words each. Index n must be ≤ 255 (IN_BUF[256] would alias OUT_BUF[0]).
- COEF, N_SAMPLES and IN_BUF writes are ignored while BUSY, and OUT_BUF reads return 0 while BUSY. There is no overlap of loading and computing.
- OUT_BUF is valid only after DONE = 1, and only entries 0..N−1 are meaningful.

## 6. Control Semantics

The control and status registers coordinate computation between the Processing System and the FIR datapath. The following table describes the expected register behaviour during normal operation, computation completion, error handling and reset.

| Event | BUSY | DONE | ERROR | CYCLES |
|---|---|---|---|---|
| Accepted START (idle) | 0→1 | cleared | cleared | cleared to 0 |
| Block finishes | 1→0 | set (same edge) | unchanged | frozen at final count |
| START while BUSY | unchanged | unchanged | set | unchanged; the block keeps running |
| SOFT_RESET | cleared | cleared | cleared | cleared |
| SOFT_RESET and START together | SOFT_RESET wins | | | |

- STATUS bits: BUSY = bit 0, DONE = bit 1, ERROR = bit 2.
- DONE is sticky until the next accepted START or SOFT_RESET.
- The effects of START and SOFT_RESET are visible before the write response, so polling right after `fir_start` can never see the previous block's DONE.
- ERROR does not abort the running block; the driver should keep polling for DONE or issue SOFT_RESET.
- A START request received while the accelerator is in the RUN or DRAIN state is rejected, and the ERROR flag is asserted. A START request coinciding with the completion edge follows the same rule.

## 7. Driver API correspondence

The reference API from the T-1 description, with the hardware operations behind each function:

| Function | Hardware operations (offsets from `base`) | Notes |
|---|---|---|
| `fir_init(base)` | Record `base`. Write `0x2` to CTRL (`0x000`). Read ID (`0x00C`) and compare with `0xF1A00100`. | Return an error on mismatch |
| `fir_set_coefs(base, coefs)` | Write COEF[k] at `0x010 + 4k`, k = 0..15 | Idle only. Optional read-back, comparing sign-extended values |
| `fir_load(base, samples, n)` | Write sample i at `0x400 + 4i`, i = 0..n−1 | Idle only. Bound n ≤ 256 |
| `fir_start(base)` | Write `0x1` to CTRL | Returns at once. BUSY = 1 on return |
| `fir_is_done(base)` | Read STATUS (`0x004`), return bit 1 | Treat ERROR (bit 2) as a fault |
| `fir_read(base, out, n)` | Read OUT_BUF[i] at `0x800 + 4i`, cast to `int16_t` | Only after DONE; n ≤ N |
| `fir_run(base, in, out, n)` | load, start, poll with timeout, read | On timeout, write `0x2` to CTRL and report an error |

**Gaps in the reference API that Member B must decide (OPEN / TBD):**

| Gap | Hardware needs | Proposal |
|---|---|---|
| Setting N | N_SAMPLES at `0x008` must be written (and read back) before **every** block, even when n = 256, because SOFT_RESET keeps the old value | Fold into `fir_load`, or add `fir_set_n` |
| Reading cycles | CYCLES at `0x050` | Add `fir_get_cycles` (an extension to the reference API) |
| Soft reset on timeout | CTRL bit 1 | Add `fir_soft_reset`, or use CTRL directly inside `fir_run` |
| Timeout value | Compute is about 266–275 clocks (a prediction), but AXI access time dominates | Choose a generous bound; Member B decides |

Register access must go through two accessor functions (read32 and write32), so the simulation environment can substitute AXI verification IP while the **driver source stays unmodified**. The accessor definitions belong in a separate platform file, not in the driver source.

### Additional Driver Operations

The driver also handles configuration and performance-monitoring operations required by the hardware interface.

| Operation | Register | Purpose |
|---|---|---|
| Configure block length | `N_SAMPLES` (`0x008`) | Set the number of samples to process |
| Read computation cycles | `CYCLES` (`0x050`) | Retrieve the accelerator's computation-cycle count |
| Software reset | `CTRL` (`0x000`) | Reset the accelerator control state |

## 8. Design Choices and Interface Deviations

The accelerator uses a custom register map based on the T-1 reference interface. The following design choices extend or define aspects of the reference interface to support the selected hardware architecture and software driver.

| # | Design Choice / Deviation | Rationale |
|---|---|---|
| D1 | 36-bit exact accumulator instead of the 32-bit sum specified in the reference description | Provides sufficient width to preserve the exact sum of 16 signed 32-bit products without intermediate overflow. |
| D2 | Additional `CYCLES` register at `0x050` | Provides software access to the accelerator's computation-cycle count. |
| D3 | Configurable block length of 1–256 samples, with a default of 256 | Supports variable-length blocks while retaining the 256-sample benchmark configuration. |
| D4 | IP identification value `0xF1A00100` | Provides a constant identifier and version value for driver initialisation. |
| D5 | Defined write-strobe handling for 16-bit register and buffer data | Ensures consistent handling of 16-bit values transferred through 32-bit AXI4-Lite words. |
| D6 | Writes to coefficient, configuration and input registers are ignored while BUSY | Prevents modification of data currently being processed. |
| D7 | Defined response behaviour for reserved and unsupported addresses within the mapped window | Provides predictable bus behaviour for software accesses. |
| D8 | AXI protection signals and unaligned accesses follow the conventions defined in the register-map specification | Maintains consistent address and access handling between the RTL and driver. |


