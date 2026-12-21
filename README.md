# T-1: Zynq FIR Accelerator (AXI4-Lite IP and Vitis Driver)

**Project ID:** T-1, Winter Semiconductor School 2026, SSA IIT Bombay Chapter (with Silicon Setu)

## Authors

| Member | Role | Name |
|---|---|---|
| A | Hardware: FIR engine RTL, AXI4-Lite slave, simulation, block design, timing and utilisation | Sanvi Majare |
| B | Software: golden model and vectors, C reference, driver, Vitis app, timing harness | Sayali Mahajan |

## Summary

A 16-tap fixed-point FIR filter accelerator implemented in the Programmable Logic (PL) of a Zynq-7000 SoC and controlled by the ARM Processing System (PS) through an AXI4-Lite memory-mapped register interface. The project combines custom hardware acceleration with a bare-metal C software driver, enabling functional verification and performance comparison between software and hardware implementations.

The accelerator is designed to process input blocks using a programmable FIR kernel, with configurable coefficients, dedicated input/output buffers and a parallel multiply-accumulate datapath.

### Objectives

- Design and implement a hardware FIR accelerator that produces bit-exact results matching the Python and C reference models.
- Develop a reusable AXI4-Lite interface and a bare-metal C driver for configuring, executing and retrieving FIR computations.
- Verify functional correctness through simulation and hardware testing using predefined corner cases and randomly generated input blocks.
- Achieve timing closure at 100 MHz and evaluate FPGA resource utilisation and power.
- Measure and compare software and hardware execution times, reporting both compute-only and end-to-end acceleration performance.

### Kernel
The accelerator implements a 16-tap causal FIR filter operating on input blocks of (N) samples. Each output sample is computed as:
```
y[n] = saturate16( ( sum over k = 0..15 of h[k] * x[n-k]  +  0x4000 ) >> 15 )      x[m] = 0 for m < 0
```

where samples preceding the beginning of a block are treated as zero.

Numerical representation:
- Input samples: signed 16-bit two's-complement integers.
- Filter coefficients: signed 16-bit Q1.15 fixed-point values.
- Products: signed 32-bit values.
- Accumulator: signed 36-bit exact sum.
- Output: signed 16-bit value after rounding, scaling and saturation.

Block processing: The supported block length is (N=1) to (256) samples, with a default block size of 256. Filter history is cleared at the beginning of each block, and the accelerator produces (N) output samples. The first 15 outputs are partial sums due to zero-initialised history.

The 36-bit accumulator accommodates the full sum of 16 signed 32-bit products without intermediate overflow.

For the complete mathematical definition, sample ordering, fixed-point arithmetic and block-processing conventions, refer to [`docs/kernel_definition.md`](docs/kernel_definition.md).

### Architecture

The accelerator is organised into three main components:

- **AXI4-Lite interface:** Provides the memory-mapped interface between the Zynq Processing System (PS) and the Programmable Logic (PL). It handles register access, configuration, input loading and output retrieval.
- **FIR datapath:** Implements the 16-tap fixed-point FIR computation using a parallel multiply-accumulate architecture, consisting of 16 multipliers, an adder tree, a 36-bit accumulator, rounding, scaling and saturation logic.
- **Control FSM:** Coordinates the computation by managing the accelerator's execution states, datapath operation and completion signalling.

The proposed datapath uses 16 parallel multipliers to compute the tap products, followed by accumulation and output processing. The multipliers are intended to utilise the FPGA's DSP48E1 resources, subject to synthesis and resource-utilisation analysis.

The control FSM follows three main states:

- `IDLE` — waits for a computation request.
- `RUN` — performs the FIR computation.
- `DRAIN` — completes pending datapath operations and finalises the output block.

The accelerator is designed to operate at a target clock frequency of 100 MHz.

For the detailed hardware architecture and datapath diagrams, refer to [`docs/fir_engine.md`](docs/fir_engine.md).

### Requirements and Development Environment

**Hardware platform**
- Target platform: Zynq-7000 SoC development board (exact board/device: To be confirmed).
- Programmable Logic (PL) for FIR accelerator implementation.
- Processing System (PS) for bare-metal software execution.

**FPGA development tools**
- AMD Xilinx Vivado: To be confirmed.
- AMD Xilinx Vitis: To be confirmed.

**Software and programming tools**
- C for the software reference implementation and bare-metal driver.
- Python for the golden model and test-vector generation.
- Python version: To be confirmed.
- Verilog/SystemVerilog for RTL development.
- Git and GitHub for version control and collaboration.

### Reproducing the Results

The project will include scripts to automate the FPGA build, simulation and verification workflows.

A single-command rebuild and reproduction workflow will be provided once the implementation and automation scripts are in place. Instructions for running simulations, generating test vectors and reproducing performance measurements will be documented alongside the corresponding scripts.

## Documentation

| Document | Content |
|---|---|
| [`spec/register_map.md`](spec/register_map.md) | AXI4-Lite register map and access rules (provisional) |
| [`spec/fir_engine.md`](spec/fir_engine.md) | Hardware architecture, block diagram, FSM and sequence diagrams |
| [`spec/interface_compatibility.md`](spec/interface_compatibility.md) | Hardware/software compatibility statement and driver mapping |
| [`spec/kernel_definition.md`](spec/kernel_definition.md) | Kernel and test-vector definition (Member B) |
| [`spec/T1_FIR_Design_Parameters_Revision_C.pdf`](spec/T1_FIR_Design_Parameters_Revision_C.pdf) | Design baseline (Revision C) |

## Repository Structure

The repository is organised into documentation, hardware design, software development, verification and project results.

```text
T1-FIR-Accelerator/
│
├── README.md
├── LICENSE
├── THIRD_PARTY.md
│
├── spec/
│   ├── kernel_definition.md
│   ├── register_map.md
│   ├── fir_engine.md
│   ├── interface_compatibility.md
│   └── T1_FIR_Design_Parameters_Revision_B.pdf
│
├── rtl/                    # Planned: RTL implementation
├── tb/                     # Planned: Simulation testbenches
├── vectors/                # Planned: Input and expected-output vectors
├── sw/                     # Planned: C/Python models and Vitis software
├── scripts/                # Planned: Automation and analysis scripts
├── results/                # Planned: Simulation and implementation results
└── report/                 # Planned: Final project report
```

## Licence

Code, RTL, scripts and testbenches: Apache License 2.0 (SPDX identifier in every source file). Report, specification and figures: Creative Commons Attribution 4.0 (CC BY 4.0).

- **Documentation and original figures:** Licensed under the
  [Creative Commons Attribution 4.0 International (CC BY 4.0)](
  https://creativecommons.org/licenses/by/4.0/
  ) licence.

## Demo

TBD: link to a recording of five minutes or less, or a note that the demo will be given live.

## AI-use disclosure

Drafts of `spec/register_map.md`, `spec/fir_engine.md`, `spec/interface_compatibility.md`, the Revision C design-parameters PDF and this README were prepared with AI assistance (Claude, Anthropic) and reviewed and verified by the authors.
