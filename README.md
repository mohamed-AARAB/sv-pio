# ahb5_pio

> Independent AMBA® 5 AHB subordinate programmable I/O peripheral IP block compatible with the RP2350 PIO v1 ISA (FPGA & ASIC)

- **VLNV**: `moha:moha:ahb5_pio:0.1.0`
- **Bus**: AMBA® 5 AHB Subordinate (`32`-bit data, `14`-bit addr incl. `+0x0000`–`+0x3000` atomic aliases)
- **Reset Policy**: `async_low`
- **Target Clock**: `200.0 MHz` (`5.0 ns`) | Default ASIC PDK: `sky130A`
- **License**: `Apache-2.0 WITH SHL-2.1` (Solderpad Hardware License v2.1; see [LICENSE](LICENSE), [NOTICE](NOTICE), and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md))

## Quickstart (Editor-Agnostic / Neovim + Minimal Docker)

Edit RTL natively in Neovim (with `.svls.toml` and `verible.filelist` preconfigured for LSP) and run EDA targets transparently inside the minimal container:

```bash
# 1. Build the minimal multi-stage EDA container once
make docker-build

# 2. Run static lint (Verilator + slang + Verible), cocotb sim, formal, synth, and docs
make ENV=docker lint
make ENV=docker sim
make ENV=docker formal
make ENV=docker synth
make ENV=docker docs
```

## Directory Layout

| Path | Purpose |
| :--- | :--- |
| `rtl/` | Synthesizable SystemVerilog (`ahb5_pio_pkg.sv`, `ahb5_pio_ahb5_if.sv`, `ahb5_pio_core.sv`, `ahb5_pio_top.sv`, `prim/`) |
| `csr/` | SystemRDL 2.0 register map (`ahb5_pio.rdl`) & PeakRDL automation |
| `tb/cocotb/` | `pytest` + `cocotb` verification suite + reusable AHB5 Manager BFM |
| `tb/formal/` | SymbiYosys formal verification harness checking adherence to the AMBA® 5 AHB protocol specification |
| `lint/` | Single-source `sv_filelist.f`, Verible format/lint rules, Verilator waivers, `slang` flags |
| `synth/` | Yosys (`yosys-slang`) generic synth, ASIC (LibreLane/OpenLane2 + SDC), FPGA (XDC) |
| `docs/` | Sphinx + Breathe + Doxygen (with SV filter) + WaveDrom + Symbolator datasheet |
| `docker/` | Hyper-optimized multi-stage `Dockerfile` (`ci-lint` & `dev`) + host-UID wrapper |

## Patent, Clean-Room & Non-Affiliation Notice

`ahb5_pio` is an independent, clean-room SystemVerilog implementation written solely from publicly documented behavioral interfaces and timing specifications for educational and research purposes. It is **not** affiliated with, endorsed by, sponsored by, or derived from RTL or proprietary design materials of Raspberry Pi Ltd, Arm Limited, or Advanced Micro Devices, Inc.

**Third-Party Patents:** Implementing a programmable I/O subsystem compatible with the RP2040/RP2350 PIO architecture may implicate third-party patent rights—including patents held by Raspberry Pi Ltd (e.g., US 12,730,766 B2, EP 21830476, and related family members). The Solderpad Hardware License v2.1 applies strictly to Rights and Patents owned by contributors to this project and **does not grant any license to third-party patents**. Anyone planning commercial deployment, FPGA bitstream distribution, or ASIC fabrication should independently evaluate patent exposure in their jurisdiction and obtain legal advice or a license where appropriate.

## Trademarks

Raspberry Pi is a trademark of Raspberry Pi Ltd. Arm and AMBA are registered trademarks of Arm Limited (or its subsidiaries) in the US and/or elsewhere. AMD, Zynq, and Vivado are trademarks of Advanced Micro Devices, Inc. All product names are used solely for identification and factual compatibility purposes.
