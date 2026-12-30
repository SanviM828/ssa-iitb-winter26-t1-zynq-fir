<!-- SPDX-License-Identifier: CC-BY-4.0 -->

# T-1 FIR Accelerator: AXI4-Lite Register Map


This document defines the memory-mapped register interface of the T-1 FIR Accelerator. It specifies the register addresses, access permissions, bit fields, reset behaviour and software-to-hardware transaction sequence.

The register map serves as the common interface specification for the RTL implementation, software driver and verification environment. Hardware and software implementations must follow the same register definitions and access conventions.

## 0. Document Conventions

The following conventions are used throughout this document:

| Convention | Description |
|---|---|
| `R` | Read-only register |
| `W` | Write-only register |
| `R/W` | Read/write register |
| Reserved | Bits or address locations reserved for future use |
| `0x` | Hexadecimal notation |
| `[n:m]` | Bit range from bit n to bit m, inclusive |

All register offsets are byte addresses relative to the accelerator's base address. Unless otherwise specified, registers are 32 bits wide and word-aligned.

## 1. Interface Overview

| Property | Description |
|---|---|
| Protocol | AXI4-Lite slave interface |
| Data width | 32 bits |
| Address width | 12 bits |
| Address window | 4 KB (`0x000`–`0xFFF`) |
| Base address | Assigned through the Vivado Address Editor |
| Clock | `ACLK`, target frequency 100 MHz |
| Reset | `ARESETN`, active-low reset |
| Register width | 32 bits |
| Register alignment | 4-byte aligned |
| Bus responses | `OKAY` for supported register accesses |

The accelerator uses a memory-mapped AXI4-Lite interface. The Processing System accesses its control, configuration, input and output registers through the assigned base address.

## 2. Address map

### 2.1 Decode

`addr[11:10]` selects the region and `addr[9:2]` is the word index inside it.

| `addr[11:10]` | Region | Byte range |
|---|---|---|
| `00` | Control / status / coefficients / reserved | `0x000`..`0x3FF` |
| `01` | IN_BUF | `0x400`..`0x7FF` |
| `10` | OUT_BUF | `0x800`..`0xBFF` |
| `11` | Reserved | `0xC00`..`0xFFF` |

### 2.2 Register Address Map

| Offset | Last Byte | Register | Access | Reset Value |
|---|---|---|---|---|
| `0x000` | `0x003` | CTRL | W | `0x00000000` |
| `0x004` | `0x007` | STATUS | R | `0x00000000` |
| `0x008` | `0x00B` | N_SAMPLES | R/W | `0x00000100` |
| `0x00C` | `0x00F` | ID | R | `0xF1A00100` |
| `0x010`–`0x04C` | `0x04F` | COEF[0..15] | R/W | `0x00000000` |
| `0x050` | `0x053` | CYCLES | R | `0x00000000` |
| `0x054`–`0x3FC` | `0x3FF` | Reserved | — | — |
| `0x400`–`0x7FC` | `0x7FF` | IN_BUF[0..255] | W | Undefined |
| `0x800`–`0xBFC` | `0xBFF` | OUT_BUF[0..255] | R | Undefined |
| `0xC00`–`0xFFC` | `0xFFF` | Reserved | — | — |

### 2.3 Arithmetic check of every range

| Item | Formula | Result |
|---|---|---|
| COEF[k] address | `0x010 + 4k` | k=0 → `0x010`; k=7 → `0x02C`; k=15 → `0x010 + 0x3C = 0x04C` |
| COEF block size | 16 words × 4 B | 64 B = `0x040`; ends at `0x04F` |
| CYCLES | first free word after COEF | `0x04C + 4 = 0x050` |
| Used words in region `00` | CTRL, STATUS, N_SAMPLES, ID (4) + COEF (16) + CYCLES (1) | 21 words (indices 0..20) |
| Reserved low block | `0x054`..`0x3FF` | (0x3FC − 0x054)/4 + 1 = 235 words = 940 B |
| Region `00` total | 21 + 235 | 256 words = 1024 B = `0x400`  |
| IN_BUF[n] address | `0x400 + 4n` | n=100 → `0x590`; n=255 → `0x400 + 0x3FC = 0x7FC` |
| IN_BUF size | 256 × 4 B | 1024 B  |
| OUT_BUF[n] address | `0x800 + 4n` | n=100 → `0x990`; n=255 → `0xBFC` |
| Upper reserved block | `0xC00`..`0xFFF` | 256 words = 1024 B |
| Whole window | 4 × 1024 B | 4096 B = 4 KB  (`0xFFF` is the last byte) |

A sample index n must satisfy 0 ≤ n ≤ 255. IN_BUF[256] would be `0x800`, which is OUT_BUF[0], so the driver must bounds-check n.

## 3. Register definitions

### 3.1 CTRL (`0x000`), write-only

| Bits | Name | Access | Description |
|---|---|---|---|
| 0 | START | W, self-clearing | Writing 1 requests a start (see rules below) |
| 1 | SOFT_RESET | W, self-clearing | Writing 1 aborts and clears the IP state (see rules below) |
| 31:2 | reserved | W | Write 0. Writing 1 has no effect |

Reads return `0x00000000`.

- Bits take effect only if `WSTRB[0] = 1`.
- **SOFT_RESET wins** if both bits are written together. No ERROR is raised in that case.
- **START accepted** (BUSY = 0 in the preceding cycle, see section 4.5; WSTRB[0] = 1, WDATA[0] = 1, SOFT_RESET not set): clears DONE, ERROR and CYCLES, sets BUSY, and begins computing with the current N_SAMPLES and COEF values.
- **START while BUSY:** the request is ignored, ERROR is set, and the running block continues. CYCLES is untouched.
- **SOFT_RESET:** aborts any computation and clears BUSY, DONE, ERROR and CYCLES. COEF, N_SAMPLES and buffer contents are **kept**. After an abort, OUT_BUF content is not valid.

### 3.2 STATUS (`0x004`), read-only

| Bit | Name | Meaning |
|---|---|---|
| 0 | BUSY | 1 from an accepted START until the block finishes (or SOFT_RESET) |
| 1 | DONE | Set on the **same clock edge** that BUSY clears and the last CYCLES increment happens. Sticky: cleared only by the next accepted START or SOFT_RESET. |
| 2 | ERROR | Set when a START request arrives while BUSY. Cleared by the next accepted START or SOFT_RESET. |
| 31:3 | reserved | Read 0 |

Writes are ignored.

Reachable (ERROR, DONE, BUSY) combinations:

| ERROR | DONE | BUSY | Meaning |
|---|---|---|---|
| 0 | 0 | 0 | Idle, no completed block since reset or soft reset |
| 0 | 0 | 1 | Computing |
| 0 | 1 | 0 | Block complete, OUT_BUF valid |
| 1 | 0 | 1 | Computing; a START was rejected during this run |
| 1 | 1 | 0 | Block complete; a START was rejected during the run, or on the completion edge (section 4.5) |

All other combinations are unreachable. BUSY and DONE are never both 1, and ERROR exists only from a rejected START until the block ends (when it stays alongside DONE) or until SOFT_RESET clears it. An ERROR does **not** abort the running block.

### 3.3 N_SAMPLES (`0x008`), read/write

| Bits | Name | Reset | Description |
|---|---|---|---|
| 8:0 | N | `0x100` | Block length, valid 1..256 |
| 31:9 | reserved | 0 | Read 0 |

Reads return N zero-extended. Reads are allowed at any time.

**Write rule (OPEN, recommended `[RC]`):** a write is accepted only if all of the following hold. Otherwise the whole write is ignored, the old value is kept, no ERROR is raised, and the response is still `OKAY`:
1. The IP is not BUSY.
2. `WSTRB[1:0] = 2'b11`.
3. The value formed from the strobed byte lanes is in the range 1..256. Lanes with `WSTRB = 0` count as 0, so only data the master marked valid is checked; for a full 32-bit write this is `WDATA[31:0]`.

There is no byte-lane merging, and no aliasing (0x300 is rejected; it is *not* read as 256). The driver validates n, writes it, and **reads it back**. `SOFT_RESET` keeps `N_SAMPLES` (only `ARESETN` restores 256), so the driver must write `N_SAMPLES` before **every** block, even when n = 256.

`[TM]` alternative: merge the enabled byte lanes with the old value, then validate only bits 8:0 (bits 15:9 ignored). See section 7, item R1.

### 3.4 ID (`0x00C`), read-only

| Bits | Value | Meaning |
|---|---|---|
| 31:16 | `0xF1A0` | "FIR" IP identifier (our choice; `[REF]` says "a constant you choose") |
| 15:0 | `0x0100` | Version 1.0 (major in bits 15:8, minor in bits 7:0) |

Reset value `0xF1A00100`. Writes are ignored. The ID **must be bumped with any change to this map**.

### 3.5 COEF[0..15] (`0x010`..`0x04C`), read/write

- COEF[k] is at `0x010 + 4k`.
- Each coefficient is a signed 16-bit two's-complement **Q1.15** value, stored in bits [15:0]. The real value is `COEF / 2^15`.
- Bits [31:16] of a write are ignored. **Reads return bits [15:0] sign-extended to 32 bits** (bits 31:16 = bit 15).
- Tap mapping: **h[0] multiplies the newest sample x[n]; h[15] multiplies the oldest, x[n−15].**
- Reset value 0 (PROPOSED). Writes are ignored while BUSY. Reads are allowed at any time.

### 3.6 CYCLES (`0x050`), read-only

32-bit hardware compute-time counter. It exists because the T-1 description requires "a counter in the IP, readable by software" but gives it no offset (PROPOSED, an allowed adjustment).

- Cleared to 0 on an accepted START and on SOFT_RESET. A rejected START does not touch it.
- It counts accelerator clock periods in which BUSY = 1. The first active period after START acceptance counts as 1, and the final active period is also counted.
- Timeline: START accepted at edge E0 (counter cleared); BUSY = 1 during the periods ending at E1..Ek; DONE is set and BUSY cleared at Ek; the counter increments at E1..Ek. So **CYCLES = k**. The counter and DONE update on the same edge, so software that sees DONE reads the final value.
- Holds its final value until the next accepted START or SOFT_RESET. A read while BUSY returns the running count, which is meaningful only after DONE.
- Wraps modulo 2^32 (about 43 s at 100 MHz; unreachable in normal use).
- Compute time = CYCLES × clock period (10 ns at 100 MHz). It excludes AXI transfers.
- The *value* depends on the final pipeline depth. The prediction is recorded in `fir_engine.md` section 17.

### 3.7 IN_BUF[0..255] (`0x400`..`0x7FC`), write-only

- Input sample n is at `0x400 + 4n`. It is a signed 16-bit two's-complement integer in bits [15:0]; bits [31:16] are ignored.
- Reads return 0. Writes while BUSY are ignored.
- Contents survive blocks and SOFT_RESET. Contents after power-up or `ARESETN` are undefined (not cleared).
- Only samples 0..N−1 are used. Writing a sample does **not** affect DONE.

### 3.8 OUT_BUF[0..255] (`0x800`..`0xBFC`), read-only

- Output sample n is at `0x800 + 4n`, sign-extended from 16 to 32 bits. Writes are ignored.
- **Valid only after DONE = 1.** Only entries 0..N−1 are written by the engine; entries ≥ N hold stale data.
- **Reads while BUSY return 0.**
- Reads while BUSY = 0 and DONE = 0 (for example after SOFT_RESET) return stale or undefined data, whether to force 0. The driver must read only after DONE = 1.
- Contents persist until the next accepted START begins overwriting them.

### 3.9 Reserved space

`0x054`..`0x3FC` and `0xC00`..`0xFFC`: reads return 0, writes are ignored, and the response is `OKAY` (never an error), so a driver bug cannot hang or abort the processor.

## 4. Access rules

### 4.1 Write strobes (WSTRB)

The driver always issues full 32-bit writes (`WSTRB = 4'b1111`).

| Target | Takes effect only if | Notes |
|---|---|---|
| CTRL | `WSTRB[0] = 1` | Bits 1:0 only |
| N_SAMPLES | `WSTRB[1:0] = 2'b11` and the value is valid and not BUSY | OPEN, see 3.3 |
| COEF[k], IN_BUF[n] | `WSTRB[1:0] = 2'b11` and not BUSY | OPEN, see section 7 R1 |
| All others | n/a | Writes ignored |

- `WSTRB[3:2]` are never used.
- `WSTRB = 4'b0000` changes nothing and returns `OKAY`.
- A 16-bit store to the upper half-word (`WSTRB = 4'b1100`) is silently ignored. This is a documented deviation (see `interface_compatibility.md`).

### 4.2 Behaviour while BUSY

| Access | While BUSY |
|---|---|
| CTRL START | Ignored, ERROR set |
| CTRL SOFT_RESET | Aborts, clears BUSY/DONE/ERROR/CYCLES |
| STATUS, ID | Readable as normal |
| N_SAMPLES, COEF | Reads allowed; writes ignored |
| CYCLES | Read returns the running count |
| IN_BUF | Writes ignored; reads 0 |
| OUT_BUF | Reads return 0; writes ignored |

Consequence: there is no overlap of loading the next block with computing the current one.

### 4.3 Ordering rule (PROPOSED `[RC]`)

The effects of an accepted START or SOFT_RESET on BUSY, DONE, ERROR and CYCLES are visible **before** BRESP is returned. A STATUS read issued after the write completes therefore never sees a stale DONE = 1 from the previous block.

### 4.4 Reset behaviour

| State | After `ARESETN` | After SOFT_RESET |
|---|---|---|
| BUSY, DONE, ERROR | 0 | 0 |
| CYCLES | 0 | 0 |
| N_SAMPLES | `0x100` | kept |
| COEF | 0 | kept |
| IN_BUF, OUT_BUF | undefined | kept (OUT_BUF may be partial after an abort) |
| Sample-history registers | not software-visible; cleared at the next START | same |

### 4.5 START coincident with block completion (PROPOSED `[RC]`)

A START is accepted only if BUSY was 0 in the clock cycle before the write is processed. A START processed on the very clock edge on which the block completes (BUSY clears, DONE sets) is therefore treated as a START while BUSY: it is ignored and ERROR is set, giving (ERROR, DONE, BUSY) = (1, 1, 0). Software then sees DONE = 1 with ERROR = 1 and must issue a new START.

## 5. Software-to-hardware transaction sequence

| Step | Driver function | Bus operation | Expected hardware behaviour |
|---|---|---|---|
| 1 | `fir_init` | Write `0x2` to CTRL. Read ID (`0x00C`) and compare with `0xF1A00100`. | Soft reset; STATUS reads `0`. Fail on ID mismatch. |
| 2 | `fir_set_coefs` | Write COEF[k] at `0x010 + 4k`, k = 0..15 (the `int16_t` value; sign- or zero-extended both work). Optionally read back (sign-extended). | Must be idle (BUSY = 0). |
| 3 | configure N (see section 7 R4) | Write n to N_SAMPLES **before every block, even if n = 256**, and **read back**. | Out-of-range values are silently rejected. SOFT_RESET does not restore the default 256, so a stale N would otherwise be reused. |
| 4 | `fir_load` | Write sample n to `0x400 + 4n`, n = 0..N−1 | Must be idle. |
| 5 | `fir_start` | Write `0x1` to CTRL | After the write completes: BUSY = 1, DONE = 0, ERROR = 0, CYCLES = 0. |
| 6 | `fir_is_done` / poll | Read STATUS until bit 1 (DONE) = 1, with a timeout | CYCLES freezes at DONE. |
| 7 | `fir_read` | Optionally read CYCLES (`0x050`). Read OUT_BUF[n] at `0x800 + 4n`, n = 0..N−1 and cast to `int16_t`. | Valid only after DONE. |
| Recovery | n/a | Write `0x2` to CTRL (for example after a poll timeout) | Aborts; clears BUSY/DONE/ERROR/CYCLES. |

Access counts per block at N = 256 (the 16 coefficient writes are done once): 256 IN_BUF writes + 1 N_SAMPLES write + 1 N_SAMPLES read-back + 1 START + p STATUS reads (p ≥ 1) + 256 OUT_BUF reads = **515 + p**, or 516 + p with a CYCLES read.

If ERROR is seen while polling, a START was rejected. The original block keeps running, so either keep polling for DONE or issue SOFT_RESET.

## 6. Interface Design Notes

The register interface follows the AXI4-Lite memory-mapped structure specified for the T-1 FIR Accelerator.

The implementation includes the following interface features:

- A dedicated control register for START and SOFT_RESET operations.
- A status register exposing BUSY, DONE and ERROR flags.
- A configurable block-length register.
- Programmable filter coefficient storage.
- Dedicated input and output buffers.
- A hardware cycle counter for measuring accelerator computation time.

The register map is designed to provide a consistent interface between the Processing System, hardware datapath and software driver.

## 7. Design Conventions

The following conventions define the expected behaviour of the accelerator interface.

| Item | Design Convention |
|---|---|
| Write strobes | Full 32-bit writes are used by the software driver. |
| N_SAMPLES validation | Valid block lengths are 1–256 samples. |
| Address alignment | Register accesses use 4-byte-aligned addresses. |
| Reserved register bits | Reserved bits read as zero and writes have no effect. |
| Output validity | Output data is read after the DONE flag is asserted. |
| Cycle counter | CYCLES measures accelerator computation time in clock cycles. |
| Reset behaviour | ARESETN performs hardware reset; SOFT_RESET clears accelerator execution state. |

### Freeze Declaration

We have reviewed and agreed upon the AXI4-Lite register map documented above.
Both team members agree that:
This document defines the agreed hardware-software interface.
The RTL implementation and Vitis driver will follow this register map.
Any future changes to the register map must be discussed and approved by both members before implementation.

| Team Member | Role | Date |
|---|---|---|
| Sanvi Majare | Hardware / RTL | 12 December 2026 |
| Sayali Mahajan | Software / Driver | 12 December 2026 |
