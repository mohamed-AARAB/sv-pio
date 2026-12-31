# pio (`moha:periph:pio`)

> Independent multi-bus programmable I/O peripheral IP block compatible with the RP2350 PIO v1 ISA (FPGA & ASIC)

- **VLNV**: `moha:periph:pio:0.2.0`
- **Buses**: AMBA® 5 AHB (`BUS=ahb5`) and AMBA® 4 AXI4-Lite (`BUS=axil`), `32`-bit data, `14`-bit addr incl. `+0x0000`–`+0x3000` atomic aliases; extensible to APB / Wishbone via `rtl/bus/`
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
| `rtl/` | Bus-agnostic PIO subsystem (`pio_pkg.sv`, `pio_subsys.sv`, `pio_atomic_if.sv`, `pio_core.sv`, `pio_{sm,fifo,clkdiv,imem}.sv`, `prim/`) + pluggable bus adapters in `rtl/bus/` (`pio_ahb5_{if,top}.sv`, `pio_axil_{if,top}.sv`) |
| `csr/` | SystemRDL 2.0 register map (`pio.rdl`) & PeakRDL automation |
| `tb/cocotb/` | `pytest` + `cocotb` verification suite + bus-agnostic BFM factory (`bus_bfm.py`, `ahb5_bfm.py`, `axil_bfm.py`) |
| `tb/formal/` | SymbiYosys formal verification harnesses (`pio_atomic_if.sby`, `pio_ahb5_if.sby`, `pio_axil_if.sby`) |
| `lint/` | Layered filelists (`pio_core.f`, `bus_ahb5.f`, `bus_axil.f`), Verible rules, Verilator waivers, `slang` flags |
| `synth/` | Yosys (`yosys-slang`) generic synth, ASIC (LibreLane/OpenLane2 + SDC), FPGA (XDC) |
| `docs/` | Sphinx + Breathe + Doxygen (with SV filter) + WaveDrom + Symbolator datasheet |
| `docker/` | Hyper-optimized multi-stage `Dockerfile` (`ci-lint` & `dev`) + host-UID wrapper |

## Development & AI Assistance Notice

Portions of the RTL boilerplate, testbenches, scripts, and documentation in `sv_pio` were drafted with the assistance of AI coding tools under human architectural direction and review. All code is verified against the RP2350 PIO v1 behavioral specification through static linting (Verilator, `slang`, Verible), SymbiYosys formal proofs, cocotb and portable SystemVerilog simulations, and Yosys synthesis in CI.

## Patent, Clean-Room & Non-Affiliation Notice

`sv_pio` is an independent, clean-room SystemVerilog implementation written solely from publicly documented behavioral interfaces and timing specifications for educational and research purposes. It is **not** affiliated with, endorsed by, sponsored by, or derived from RTL or proprietary design materials of Raspberry Pi Ltd, Arm Limited, or Advanced Micro Devices, Inc.

**Third-Party Patents:** Implementing a programmable I/O subsystem compatible with the RP2040/RP2350 PIO architecture may implicate third-party patent rights, including patents held by Raspberry Pi Ltd (e.g., US 12,730,766 B2, EP 21830476, and related family members). The Solderpad Hardware License v2.1 applies strictly to Rights and Patents owned by contributors to this project and **does not grant any license to third-party patents**. Anyone planning commercial deployment, FPGA bitstream distribution, or ASIC fabrication should independently evaluate patent exposure in their jurisdiction and obtain legal advice or a license where appropriate.

## Trademarks

Raspberry Pi is a trademark of Raspberry Pi Ltd. Arm and AMBA are registered trademarks of Arm Limited (or its subsidiaries) in the US and/or elsewhere. AMD, Zynq, and Vivado are trademarks of Advanced Micro Devices, Inc. All product names are used solely for identification and factual compatibility purposes.
