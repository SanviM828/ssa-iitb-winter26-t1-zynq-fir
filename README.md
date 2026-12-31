# T-1: Zynq FIR Accelerator (AXI4-Lite IP and Vitis Driver)

**Project ID:** T-1, Winter Semiconductor School 2026, SSA IIT Bombay Chapter (with Silicon Setu)

## Authors

| Member | Role | Name |
|---|---|---|
| A | Hardware: FIR engine RTL, AXI4-Lite slave, simulation, block design, timing and utilisation | Sanvi Majare |
| B | Software: golden model and vectors, C reference, driver, Vitis application and timing harness | Sayali Mahajan |

## Summary

A 16-tap fixed-point FIR filter accelerator implemented in the Programmable Logic (PL) of a Zynq-7000 SoC, with an AXI4-Lite memory-mapped interface for configuration and data transfer.

The project combines custom hardware acceleration with a bare-metal C software driver. The accelerator uses programmable coefficients, input/output buffers and a parallel multiply-accumulate datapath.

## Objectives

- Implement a hardware FIR accelerator with bit-exact output matching against the reference model.
- Develop a reusable AXI4-Lite interface and bare-metal C driver.
- Verify functional correctness using corner-case and randomised test vectors.
- Integrate the accelerator into a Zynq-7000 hardware design targeting 100 MHz.
- Evaluate hardware resource utilisation and compare software and hardware performance.

## Kernel Definition

The accelerator implements a 16-tap causal FIR filter operating on input blocks of N samples. Each output is calculated as:

```text
y[n] = saturate16( (sum(h[k] * x[n-k], k=0..15) + 0x4000) >> 15)

x[m] = 0 for m < 0
```

Samples preceding the beginning of a block are treated as zero.

**Numerical representation:**

- Input samples: signed 16-bit integers.
- Coefficients: signed 16-bit Q1.15 values.
- Products: signed 32-bit values.
- Accumulator: signed 36-bit.
- Output: signed 16-bit after rounding, scaling and saturation.

**Block processing:**

- Supported block length: 1 to 256 samples.
- Default block size: 256 samples.
- Filter history is cleared at the beginning of each block.
- The accelerator produces N output samples.

For the complete mathematical definition and fixed-point conventions, refer to [`docs/kernel_definition.md`](docs/kernel_definition.md).

## Hardware Architecture and Implementation

The hardware accelerator consists of three main components:

- **AXI4-Lite slave:** Handles register access, configuration and input/output data transfers.
- **FIR datapath:** Implements the 16-tap fixed-point computation using parallel multipliers, a 36-bit accumulator, rounding and saturation.
- **Control FSM:** Coordinates execution through `IDLE`, `RUN` and `DRAIN` states.

The accelerator is packaged as custom Vivado IP and integrated with the Zynq-7000 Processing System through AXI SmartConnect and reset infrastructure.

| Parameter | Value |
|---|---|
| Target device | `xc7z020clg400-1` |
| AXI base address | `0x40000000` |
| Address range | 4 KB |
| Target clock | 100 MHz |

The design was synthesised and implemented, and a bitstream was successfully generated. Post-implementation timing analysis showed positive setup and hold slack, with no unconstrained paths reported.

## Verification and Results

### RTL Simulation

The RTL testbench verifies AXI-Lite protocol behaviour and compares accelerator outputs against expected reference values using test vectors covering zero inputs, impulse response, saturation, rounding, short blocks, coefficient patterns and random inputs.

### AXI Verification IP Simulation

As a physical Zynq development board was unavailable, AMD AXI Verification IP was used as the simulation-based alternative for exercising the accelerator's AXI4-Lite interface.

A dedicated SystemVerilog testbench performed 1,000 randomised FIR blocks, transferring inputs and coefficients through AXI VIP and comparing hardware outputs against the reference model.

| Verification metric | Result |
|---|---:|
| Random blocks completed | 1,000 |
| Samples compared | 256,000 |
| Output mismatches | 0 |
| Calculated FNV-1a checksum | `0x72CCE4AE` |
| Expected checksum | `0x72CCE4AE` |
| Result | **PASS** |

The final checksum matched `board_random.checksum`.

## C Driver Against the RTL

The C driver (`sw/driver/fir_driver.c`) was run against the RTL in XSim. Its register accesses were passed through DPI-C to AMD AXI VIP.

| Verification metric | Result |
|---|---:|
| Vector sets | 10 |
| Blocks (including 1,000 random) | 1,263 |
| Failed blocks | 0 |
| AXI writes / reads | 332,023 / 411,915 |
| Bad AXI responses | 0 |
| Compute cycles | N + 7 (263 for N = 256) |

Log: results/verification/week3_driver_vip.log

**Verification limitation:** AXI VIP simulation verifies the FIR hardware and its AXI4-Lite interface. It does not constitute physical-board testing or execution of the bare-metal C driver on the Zynq ARM processor. Physical hardware validation and serial-console testing were not performed.

Implementation reports and verification evidence are available under [`results/`](results/).

## Development Environment

- **FPGA tools:** AMD Xilinx Vivado 2026.2, Vivado Simulator (XSim).
- **Verification:** AMD AXI Verification IP.
- **Hardware description:** Verilog and SystemVerilog.
- **Software:** C and Python.
- **Version control:** Git and GitHub.

## Repository Structure

The repository is organised into hardware design, software development, documentation, verification and implementation results.

```text
ssa-iitb-winter26-t1-zynq-fir/
│
├── T1_FIR_Accelerator_vivado_project/
│   └── (Vivado project files, block designs, constraints and wrappers)
│
├── docs/
│   ├── Day0/
│   ├── fir_engine.md
│   ├── interface_compatibility.md
│   ├── kernel_definition.md
│   └── register_map.md
│
├── ip_repo/                 # Packaged FIR accelerator IP
│
├── results/
│   ├── implementation/      # Bitstream and implementation reports
│   ├── simulation/          # RTL simulation results
│   └── verification/
│       ├── axi_vip/         # AXI connectivity verification
│       └── axi_vip_1000/    # 1,000-block functional regression
│
├── rtl/                     # FIR accelerator RTL modules
│
├── scripts/
│   ├── run_vip.tcl
│   ├── gen_vectors.py
│   ├── golden_fir.py
│   └── test_golden_model.py
│
├── sw/
│   ├── application/
│   ├── driver/
│   ├── platform/   # mock, xsim and zynq register access
│   └── reference/
│
├── tb/                      # RTL and AXI VIP testbenches
│
├── vectors/                 # Input and expected-output test vectors
│
├── .gitignore
├── LICENSE.md
├── README.md
└── THIRD_PARTY.md
```

## Documentation

| Document | Content |
|---|---|
| [`docs/register_map.md`](docs/register_map.md) | AXI4-Lite register map and access rules |
| [`docs/fir_engine.md`](docs/fir_engine.md) | Hardware architecture, datapath and FSM |
| [`docs/interface_compatibility.md`](docs/interface_compatibility.md) | Hardware/software compatibility and driver mapping |
| [`docs/kernel_definition.md`](docs/kernel_definition.md) | Kernel and test-vector definition |

## Licence

Code, RTL, scripts and testbenches: Apache License 2.0 (SPDX identifier in every source file). Report, specification and figures: Creative Commons Attribution 4.0 (CC BY 4.0).

Documentation and original figures: Licensed under the
  [Creative Commons Attribution 4.0 International (CC BY 4.0)](
  https://creativecommons.org/licenses/by/4.0/
  ) licence.
  
See [`LICENSE.md`](LICENSE.md) and [`THIRD_PARTY.md`](THIRD_PARTY.md) for details.

## Demo

The demonstration will be provided through a recording of five minutes or less.

## AI-use Disclosure

AI tools (Claude, Anthropic, and ChatGPT, OpenAI) were used to assist with drafting and refining project documentation, including the README, hardware design documentation, interface compatibility documentation and design-parameter material. AI assistance was also used in developing the AXI VIP regression testbench and explaining and debugging aspects of the hardware verification workflow.

AI-generated suggestions and code were reviewed by the respective authors. Documentation was cross-checked against the RTL, register definitions, block-design configuration and simulation behaviour. Register addresses, interface definitions and fixed-point arithmetic were checked against the corresponding source files and specifications.

The AXI VIP testbench was checked against the C reference-model algorithms, register map and hardware implementation. Its behaviour was verified in Vivado XSim through 256,000 output-sample comparisons and a matching FNV-1a checksum.

The authors reviewed and verified the submitted artefacts and remain responsible for their correctness.
