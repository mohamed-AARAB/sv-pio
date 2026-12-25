# ahb5_pio

> AHB5 pio peripheral IP block for FPGA and ASIC

- **VLNV**: `moha:moha:ahb5_pio:0.1.0`
- **Bus**: AMBA 5 AHB Subordinate (`32`-bit data, `12`-bit addr)
- **Reset Policy**: `async_low`
- **Target Clock**: `200.0 MHz` (`5.0 ns`) | Default ASIC PDK: `sky130A`
- **License**: `MIT`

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
| `tb/formal/` | SymbiYosys formal verification harness proving AHB5 protocol compliance |
| `lint/` | Single-source `sv_filelist.f`, Verible format/lint rules, Verilator waivers, `slang` flags |
| `synth/` | Yosys (`yosys-slang`) generic synth, ASIC (LibreLane/OpenLane2 + SDC), FPGA (XDC) |
| `docs/` | Sphinx + Breathe + Doxygen (with SV filter) + WaveDrom + Symbolator datasheet |
| `docker/` | Hyper-optimized multi-stage `Dockerfile` (`ci-lint` & `dev`) + host-UID wrapper |
