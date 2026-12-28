# Zynq-7000 FPGA Bring-Up (`fpga/zynq7000/`)

All Zynq-7000 FPGA targets (defaulting to **Zynq-7010** `xc7z010clg400-1`, overridable via `-tclargs <bus> <part>`) support **both** **AMBA® 4 AXI4-Lite (`axil`, default)** and **AMBA® 5 AHB (`ahb5`)** across two complete hardware testbench flows:

## Files
| File | Role |
| :--- | :--- |
| `pio_zynq_axil_bist.sv` / `pio_zynq_ahb5_bist.sv` | **Flow 1 (On-Chip Hardware BIST):** Autonomous 2-phase AXI4-Lite or AHB5 FSM testing `DBG_CFGINFO`, atomic SET/CLR/XOR aliases, and TX→RX PIO loopback, then running a live PIO LED/PMOD heartbeat (no CPU or JTAG needed). |
| `tb_pio_zynq_axil_bist.sv` / `tb_pio_zynq_ahb5_bist.sv` | Portable SV testbenches for both BIST tops (`SIM_FAST=1`, run in Verilator and Vivado `xsim`). |
| `pio_zynq_bist.xdc` | Shared 100 MHz constraints + pinout template for both BIST tops. |
| `create_bist_proj.tcl` | Creates the Vivado BIST project for `axil` (default) or `ahb5` and adds the matching portable SV testbenches to `sim_1`. |
| `pio_zynq_axil_wrapper.sv` / `pio_zynq_ahb5_wrapper.sv` | **Flow 2 (JTAG-to-AXI / Zynq PS):** AXI4-Lite or AHB-Lite subordinate wrapper with `prim_rst_sync` + 7-series `IOBUF` tristates. |
| `pio_zynq_axil_bd_wrap.v` / `pio_zynq_ahb5_bd_wrap.v` | Thin Verilog-2001 stubs so Vivado IP Integrator can instantiate the SV wrappers cleanly (with `X_INTERFACE_INFO` for native AXI4-Lite). |
| `pio_zynq_jtag.xdc` | Shared 100 MHz constraints + pinout template for 16 bidirectional PIO GPIOs. |
| `create_jtag_proj.tcl` | Builds a wired Vivado Block Design: native `jtag_axi` → `pio_axil_top` for `axil` (zero bridge overhead), or `jtag_axi` → `axi_ahblite_bridge` → `pio_ahb5_top` for `ahb5`, both mapped at `0x4000_0000` (16 KB). |
| `run_jtag_demo.tcl` | Vivado Hardware Manager script that works identically on both `axil` and `ahb5` bitstreams (`DBG_CFGINFO` check + live PIO square wave on `pio_gpio_io[0]`). |

## Quickstart

1. **Generate the PeakRDL CSR RTL first** (from the repo root):
   ```bash
   make ENV=docker csr
   ```
2. **Run portable SV + BIST simulations locally for both buses** (Verilator):
   ```bash
   make ENV=docker sim-sv BUS=ahb5
   make ENV=docker sim-sv BUS=axil
   ```
3. **Create a Vivado project** (defaults to `axil` on `xc7z010clg400-1`):
   ```bash
   # Flow 1: Autonomous Hardware BIST (AXI4-Lite or AHB5)
   vivado -mode batch -source fpga/zynq7000/create_bist_proj.tcl -tclargs axil xc7z010clg400-1
   vivado -mode batch -source fpga/zynq7000/create_bist_proj.tcl -tclargs ahb5 xc7z010clg400-1

   # Flow 2: Interactive JTAG-to-AXI PIO bring-up (AXI4-Lite direct or AHB5 via bridge)
   vivado -mode batch -source fpga/zynq7000/create_jtag_proj.tcl -tclargs axil xc7z010clg400-1
   vivado -mode batch -source fpga/zynq7000/create_jtag_proj.tcl -tclargs ahb5 xc7z010clg400-1
   ```
4. Uncomment and adjust the `PACKAGE_PIN` lines in the corresponding `.xdc` for your Zynq-7010 board, run Synthesis/Implementation/Bitstream, and program the FPGA.
   - For **Flow 1**, `bist_done_o` + `bist_pass_o` light up immediately and `pio_heartbeat_o` / `pio_pmod_o[3:0]` toggle from SM0 (with `mark_debug` nets ready for Vivado ILA).
   - For **Flow 2**, open Hardware Manager and run `source fpga/zynq7000/run_jtag_demo.tcl`.
