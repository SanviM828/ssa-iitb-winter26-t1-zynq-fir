<!-- SPDX-License-Identifier: CC-BY-4.0 -->

# T-1 FIR Engine: Hardware Architecture

This document describes the hardware architecture of the T-1 FIR Accelerator implemented in the Programmable Logic (PL) of a Zynq-7000 SoC. It covers the datapath, sample-history mechanism, control FSM, AXI4-Lite interface, numerical operations and expected hardware resource utilisation.

The architecture is designed around a 16-tap fixed-point FIR filter with block-based processing, a 36-bit exact accumulator and dedicated input and output buffers.

The document describes the intended hardware design and its implementation approach. Timing, resource utilisation and acceleration figures are design estimates until verified through synthesis, implementation and hardware measurements.

**Related documents:**
- [`register_map.md`](register_map.md)
- [`interface_compatibility.md`](interface_compatibility.md)
- [`kernel_definition.md`](kernel_definition.md)

## 1. Overall accelerator architecture

The accelerator consists of an AXI4-Lite slave interface, a register bank, dedicated input and output buffers, a control FSM and a parallel FIR datapath.

The Processing System (PS) configures the accelerator by writing filter coefficients and input samples into the Programmable Logic (PL). Once computation is initiated, the control FSM manages sample retrieval, datapath execution and output storage. The processed samples are written to the output buffer and made available to the PS through the AXI4-Lite interface after completion.

**Diagram 1: overall hardware block diagram** (data flow is solid, control flow is dotted)

```mermaid
flowchart TB
    subgraph PS["Zynq-7000 Processing System - ARM Cortex-A9"]
        APP["Vitis bare-metal app<br/>driver and timing harness"]
    end

    APP <-->|"AXI4-Lite 32-bit data, 12-bit address<br/>ACLK 100 MHz"| SLV

    subgraph PL["Programmable Logic - FIR IP"]
        SLV["AXI4-Lite slave<br/>address decode on addr 11:10"]

        subgraph RB["Register bank"]
            CTRLR["CTRL, N_SAMPLES, ID"]
            STATR["STATUS<br/>BUSY, DONE, ERROR"]
            COEFR["COEF 0..15<br/>16 x 16-bit Q1.15"]
            CYCR["CYCLES counter"]
        end

        IBUF["IN_BUF<br/>256 x 16-bit BRAM"]
        OBUF["OUT_BUF<br/>256 x 16-bit BRAM"]
        FSM["Control FSM<br/>IDLE, RUN, DRAIN"]

        subgraph DP["FIR datapath - one output per clock once full"]
            SHIFT["Sample history shift register<br/>x0..x15, cleared at START"]
            subgraph MULT["16 signed 16x16 multipliers - DSP48E1"]
                M0["M0: h0 * x0"]
                M1["M1: h1 * x1"]
                MD["..."]
                M15["M15: h15 * x15"]
            end
            ADDT["Registered adder tree<br/>4 levels, 32 to 36 bit"]
            ACC["36-bit exact sum acc"]
            RND["Add 0x4000"]
            SHR["Arithmetic shift right 15<br/>21-bit result"]
            SAT["saturate16"]
        end
    end

    SLV <--> RB
    SLV -->|"write samples"| IBUF
    OBUF -->|"read results"| SLV

    IBUF -->|"x[i]"| SHIFT
    SHIFT --> MULT
    COEFR -->|"h[k]"| MULT
    MULT --> ADDT --> ACC --> RND --> SHR --> SAT
    SAT -->|"y[n]"| OBUF

    RB -.->|"START, SOFT_RESET, N"| FSM
    FSM -.->|"BUSY, DONE, ERROR, count"| RB
    FSM -.->|"read address, enable"| IBUF
    FSM -.->|"clear, shift enable"| SHIFT
    FSM -.->|"write address, enable"| OBUF
```

## 2. FIR mathematical operation

For n = 0 .. N−1, with x[m] = 0 for m < 0:

```
acc[n] = sum over k = 0..15 of h[k] * x[n-k]
y[n]   = saturate16( ( acc[n] + 0x4000 ) >> 15 )        (>> is an arithmetic shift)
```

- **Tap ordering:** h[0] multiplies the newest sample x[n]; h[15] multiplies the oldest, x[n−15].
- The rounding and shift formula comes directly from the official T-1 kernel definition. Only the *arithmetic* nature of `>>` is implicit there; we state it explicitly (floor for negative values).
- For n ≥ 15, y[n] is the dot product of h with the window x[n−15..n]. The first 15 outputs are partial sums, because the earlier samples are zero.

## 3. Block-processing model

- A block has N samples, 1 ≤ N ≤ 256, default 256 (`N_SAMPLES`). The accelerator supports block lengths from N = 1 to 256 samples, with a default block length of 256. Performance benchmarking uses N = 256 unless otherwise specified.
- **State is cleared at every START.** Blocks are independent, and the output length is N with no tail flush.
- A longer stream needs software overlap: re-send the last 15 samples of the previous block and discard the first 15 outputs.
- Supporting N < 256 costs only a 9-bit comparison of the sample index with N. It adds no FSM states, because the drain length is fixed by the pipeline depth.

## 4. Numerical representation and datapath widths

| Quantity | Format | Width | Range |
|---|---|---|---|
| x[n] | signed integer (two's complement) | 16 | −32768..32767 |
| h[k] | signed Q1.15 | 16 | −1.0..+0.999969 |
| Product h·x | signed | 32 | −1,073,709,056..+1,073,741,824 (2³⁰) |
| Adder level 1 / 2 / 3 / 4 | signed | 33 / 34 / 35 / **36** | n/a |
| acc[n] exact sum | signed | **36** | **−17,179,344,896..+17,179,869,184 (2³⁴)** |
| acc + 0x4000 | signed | 36 | max 2³⁴ + 2¹⁴ < 2³⁵, so it fits |
| After `>> 15` | signed | 21 | −524,272..+524,288 |
| y[n] | signed integer | 16 | −32768..32767 |

Worst-case check:
- Maximum: 16 × (−32768)² = 16 × 2³⁰ = 2³⁴.
- Minimum: 16 × (−32768 × 32767) = −17,179,344,896.
- A 35-bit signed register tops out at 2³⁴ − 1, so it fails by one LSB. 36 bits holds both extremes with margin.

## 5. Input buffer

- 256 × 16-bit **simple dual-port block RAM**: the AXI side only writes, the engine side only reads (about one RAMB18).
- The AXI side writes sample n at `0x400 + 4n`. Writes are ignored while BUSY and reads on the AXI side return 0.
- Consequence: the engine never reads a location while the AXI side writes it, because writes are blocked during BUSY.
- **Block RAM read latency is one clock** (address in, data a cycle later). The engine pipeline accounts for this.
- There is no double-buffering in the baseline, so loading the next block cannot overlap with compute. This limitation is part of the end-to-end measurement story.

## 6. Sample-history mechanism

- Sixteen 16-bit registers x0..x15 form a shift register. x0 is the newest sample. Each RUN clock shifts x[i] in and moves every other value one step older.
- It is **cleared on an accepted START**, which implements x[m] = 0 for m < 0.
- It stops shifting once all N samples have been issued (DRAIN). No extra samples are needed, because there is no tail flush.
- The baseline architecture uses a direct-form sample-history shift register. Alternative datapath implementations may be evaluated during hardware optimisation, provided that they preserve the specified FIR functionality and numerical behaviour.

## 7. Coefficient storage

- 16 × 16-bit **flip-flop registers**, not BRAM, because all 16 values are needed every clock.
- Written through the AXI register bank; reads return the value sign-extended.
- Writes are blocked while BUSY, so coefficients are stable for a whole block.

## 8. Multiplier architecture

- 16 signed 16×16 multipliers, one per tap: Mk = h[k] × x[k].
- Each fits in one DSP48E1 (25×18 signed multiplier with a 48-bit post-adder).
- The multipliers are intended to map to DSP48E1 resources available in the Zynq-7000 FPGA fabric. Actual resource mapping and utilisation will be verified through synthesis.
- DSP input and product registers may be used to improve timing by introducing pipeline stages.

## 9. Adder tree

Sixteen 32-bit products are summed in four levels, with a register after each level (the number of registered levels is tunable):

| Level | Adders | Output width |
|---|---|---|
| 1 | 8 | 33 bits |
| 2 | 4 | 34 bits |
| 3 | 2 | 35 bits |
| 4 | 1 | 36 bits |

## 10. 36-bit Accumulator

The parallel FIR architecture uses a 36-bit register at the output of the adder tree to store the exact accumulated sum.

The accumulator width is selected based on the worst-case sum of 16 signed 32-bit products. The maximum positive value is 2^34, while the minimum negative value is −17,179,344,896. A signed 35-bit representation is insufficient to accommodate the maximum positive value, making 36 bits the minimum required width for the full supported input and coefficient ranges.

The 36-bit accumulator prevents intermediate overflow and preserves the exact result before rounding, scaling and saturation.

The accumulator is implemented as the final registered stage of the adder tree; there is no separate feedback accumulation loop in the parallel datapath.

The same 36-bit arithmetic convention is used by the hardware implementation and the software reference model to ensure bit-exact output agreement.

## 11. Rounding and scaling

- Add the constant `0x4000` (2¹⁴) to the 36-bit sum, then arithmetic-shift right by 15 and keep the 21-bit result.
- This is round-half-up: exact ties go toward +∞. For example acc = −16384 gives 0, and acc = +16384 gives 1.
- The arithmetic shift is a floor for negative values, so acc = −16385 gives −1 (not 0).

## 12. Saturation

The 21-bit shifted value v is clamped: v > 32767 → 32767; v < −32768 → −32768; otherwise the low 16 bits. The pre-clamp range is −524,272..+524,288, so 21 bits are enough.

## 13. Output buffer

- 256 × 16-bit simple dual-port BRAM: the engine writes y[n] at address n, and the AXI side reads.
- The AXI read has one clock of block RAM latency, so the AXI read response must wait for the data.
- Reads while BUSY return 0 (the data is gated after the RAM). This also keeps the engine's writes from colliding with AXI reads.
- Results are valid when STATUS.DONE = 1; entries ≥ N are stale.

## 14. Control FSM

States: **IDLE → RUN → DRAIN → IDLE**. DONE is a **sticky STATUS flag, not a separate state**: after the block finishes the engine is idle and may accept a new START, and a DONE state would duplicate IDLE. RUN is the "COMPUTE" state (the engine is feeding samples).

- **IDLE → RUN** on an accepted START: clear the history, set index = 0, CYCLES = 0, BUSY = 1, DONE = 0, ERROR = 0.
- **RUN:** read IN_BUF[i], then i++ until i = N. CYCLES increments every clock while BUSY (in RUN and in DRAIN).
- **RUN → DRAIN:** all N samples are issued. DRAIN waits for the pipeline to deliver the last output to OUT_BUF.
- **DRAIN → IDLE:** DONE = 1 and BUSY = 0 on the same edge as the final CYCLES increment.
- **START while RUN or DRAIN:** the state is unchanged and ERROR is set (no new state is needed). A START that arrives on the very clock edge where the block completes is treated the same way (ERROR and DONE both set; `register_map.md` section 4.5).
- **SOFT_RESET** from any state: return to IDLE and clear BUSY, DONE, ERROR and CYCLES.

**Diagram 2: control FSM**

```mermaid
stateDiagram-v2
    [*] --> IDLE : ARESETN
    IDLE --> RUN : START accepted
    RUN --> DRAIN : N samples issued
    DRAIN --> IDLE : last output written, DONE set
    RUN --> RUN : START rejected, ERROR set
    DRAIN --> DRAIN : START rejected, ERROR set
    RUN --> IDLE : SOFT_RESET
    DRAIN --> IDLE : SOFT_RESET
    IDLE --> IDLE : SOFT_RESET clears DONE and ERROR
    note right of RUN
        RUN is the COMPUTE state
    end note
```

## 15. AXI4-Lite register-bank interaction

- The slave accepts AW and W in either order, decodes `addr[11:10]`, and always completes with `OKAY` (it never returns an error response). Correct AXI handshakes are still required: a slave that mishandles `VALID` and `READY` can hang the processor, so the slave must be tested against a bus model in simulation before the board.
- CTRL writes become single-clock START and SOFT_RESET pulses to the FSM, which are honoured only per the WSTRB rules in `register_map.md`.
- STATUS and CYCLES are driven by the FSM. The effects of START and SOFT_RESET on BUSY, DONE, ERROR and CYCLES must be visible **before** BRESP is returned (the ordering rule).
- IN_BUF is write-only from AXI; OUT_BUF is read-only from AXI, with the read data delayed by the RAM's one clock.
- Writes to COEF, N_SAMPLES and IN_BUF are gated off while BUSY.

## 16. Transaction sequence

**Diagram 3: transaction sequence**

```mermaid
sequenceDiagram
    participant PS as PS driver
    participant REG as AXI4-Lite register bank
    participant FSM as Control FSM
    participant IB as IN_BUF
    participant DP as FIR datapath
    participant OB as OUT_BUF

    PS->>REG: write CTRL = SOFT_RESET (fir_init)
    PS->>REG: read ID, expect 0xF1A00100
    loop k = 0..15 (fir_set_coefs)
        PS->>REG: write COEF[k] at 0x010 + 4k
    end
    PS->>REG: write N_SAMPLES (every block), then read back
    loop n = 0..N-1 (fir_load)
        PS->>REG: write IN_BUF[n] at 0x400 + 4n
        REG->>IB: store low 16 bits
    end
    PS->>REG: write CTRL = START (fir_start)
    REG->>FSM: start pulse
    FSM->>REG: BUSY=1, DONE=0, ERROR=0, CYCLES=0
    REG-->>PS: write response OKAY after status updated
    loop each clock while BUSY
        FSM->>IB: read address i
        IB->>DP: sample x[i]
        DP->>OB: y[n] after pipeline latency
    end
    opt another START while BUSY
        PS->>REG: write CTRL = START
        REG->>FSM: start request while busy
        FSM->>REG: ERROR=1, block keeps running
    end
    FSM->>REG: DONE=1, BUSY=0, CYCLES final
    loop poll with timeout (fir_is_done)
        PS->>REG: read STATUS
        REG-->>PS: BUSY or DONE or ERROR bits
    end
    PS->>REG: read CYCLES
    loop n = 0..N-1 (fir_read)
        PS->>REG: read OUT_BUF[n] at 0x800 + 4n
        REG->>OB: read address n
        OB-->>REG: y[n]
        REG-->>PS: y[n] sign-extended to 32 bits
    end
```

## 17. Pipeline Latency, Throughput and Performance Estimates

**Throughput:** once the pipeline is full, one output per clock.

**Estimated reference pipeline** (adjustable; the real depth L is fixed by the RTL):

| Stage | Operation |
|---|---|
| P0 | FSM presents IN_BUF read address |
| P1 | RAM output register: x[i] available |
| P2 | Shift-register update |
| P3 | DSP input registers (AREG/BREG) |
| P4 | DSP product register (MREG) |
| P5–P8 | Adder levels 1–4 |
| P9 | Add 0x4000, shift, saturate; registered y[n] |
| P10 | Write to OUT_BUF |

That gives L ≈ 10 (Revision C estimates 10–15). Total compute time is roughly **N + L + small constant** clocks.

**Pre-implementation estimates** 
The following values are architectural estimates intended to guide implementation and performance analysis. Actual values will be obtained from Vivado synthesis, implementation and hardware measurements. 

| Quantity | Prediction | Basis |
|---|---|---|
| CYCLES at N = 256 | about 266–275 clocks (about 2.7 µs at 100 MHz) | N + L + c, L ≈ 10–15 (Revision C: N + L + 2) |
| DSP48E1 | 16 | One per multiplier |
| Block RAM | about 2 × RAMB18 | One per buffer |
| LUT / FF | order of 1–2k each | Section 18 |
| Compute-only speed-up | Revision C estimates 6.7×–22× for assumed software costs of 3–10 cycles/MAC | Assumes a 667 MHz Cortex-A9 and 3,976 MACs per block; **to be measured by Member B** |
| End-to-end speed-up | Expected below 1× | About 515 + p AXI accesses per block (including the N_SAMPLES write and read-back); programmed I/O dominates |
| Timing at 100 MHz | Not predicted; requires implementation | n/a |

Timing closure and the ≥ 3× compute-only target must be demonstrated by implementation and measurement.

## 18. FPGA Resource Utilisation Estimates

| Resource | Estimate (pre-implementation; replace with Vivado reports) |
|---|---|
| DSP48E1 | 16 (one 16×16 multiplier each) |
| Block RAM | about 2 × RAMB18 |
| Adder tree LUTs | about 8×32 + 4×33 + 2×34 + 35 ≈ 490 (one LUT per bit with carry chains) |
| Adder tree FFs | about 8×33 + 4×34 + 2×35 + 36 ≈ 510, plus 256 for the history and 256 for the coefficients |
| Overall | about 1–2k LUT and FF including AXI and control |

**Device feasibility:** The target FPGA device depends on the selected Zynq-7000 development board. The proposed architecture uses 16 parallel multipliers, with DSP48E1 utilisation as the intended implementation. The final resource mapping and device feasibility will be verified using the selected FPGA part and Vivado synthesis reports.

**Alternatives** (Revision C cycle estimates at N = 256):

| Option | DSP | Clocks | Comment |
|---|---|---|---|
| 16 parallel (baseline) | 16 | about 266 | Simplest control |
| 8 parallel | 8 | about 524 | Needs a stalling shift register |
| 4 parallel | 4 | about 1036 | May miss 3× |
| 1 sequential | 1 | about 4102 | Likely fails 3× |

The 16-parallel pipelined architecture is realistic for any Zynq-7000 device; no technical problem with it was found.

## 19. Implementation Considerations

The hardware architecture defines the functional organisation and numerical behaviour of the FIR accelerator. The following implementation parameters will be established during RTL development and verified through simulation and FPGA implementation.

| Parameter | Design Consideration |
|---|---|
| Pipeline depth | Determine the registered pipeline stages required to meet the 100 MHz clock target. |
| Datapath implementation | Implement the 16-tap parallel FIR datapath while preserving the specified numerical behaviour. |
| DSP utilisation | Verify DSP48E1 mapping through synthesis reports. |
| FPGA platform | Evaluate resource utilisation against the selected Zynq-7000 device. |
| AXI4-Lite interface | Verify register accesses, handshakes and response behaviour through simulation. |
| Numerical correctness | Ensure bit-exact agreement with the Python and C reference models. |
| Performance | Measure execution cycles, throughput and hardware/software speed-up. |

The final implementation will be evaluated against the project's functional, timing, resource-utilisation and performance requirements.