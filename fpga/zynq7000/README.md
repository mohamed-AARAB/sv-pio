# Zynq-7000 FPGA Bring-Up (`fpga/zynq7000/`)

All Zynq-7000 FPGA targets (defaulting to **Zynq-7010** `xc7z010clg400-1`, overridable via `-tclargs <part>` for Zynq-7020, etc.) live here with two complete bring-up flows:

## Files
| File | Role |
| :--- | :--- |
| `ahb5_pio_zynq_bist.sv` | **Flow 1 (On-Chip Hardware BIST):** Autonomous 2-phase AHB5 FSM testing `DBG_CFGINFO` + TX→RX PIO loopback, then running a live PIO LED/PMOD heartbeat (no CPU or JTAG needed). |
| `tb_ahb5_pio_zynq_bist.sv` | Portable SV testbench for `ahb5_pio_zynq_bist` (`SIM_FAST=1`, runs in Verilator and Vivado `xsim`). |
| `ahb5_pio_zynq_bist.xdc` | 100 MHz constraints + pinout template for BIST LEDs & PMOD outputs. |
| `create_bist_proj.tcl` | Creates the Vivado BIST project (also adds `tb/sv/tb_ahb5_pio_portable.sv` to `sim_1`). |
| `ahb5_pio_zynq_wrapper.sv` | **Flow 2 (JTAG-to-AXI / Zynq PS):** AHB-Lite subordinate wrapper with `prim_rst_sync` + 7-series `IOBUF` tristates. |
| `ahb5_pio_zynq_bd_wrap.v` | Thin Verilog-2001 stub so Vivado Block Design can instantiate the SV wrapper. |
| `ahb5_pio_zynq_jtag.xdc` | 100 MHz constraints + pinout template for 16 bidirectional PIO GPIOs. |
| `create_jtag_proj.tcl` | Builds a wired Vivado Block Design (`clk_wiz` + `jtag_axi` → `axi_ahblite_bridge` at `0x4000_0000` → PIO). |
| `run_jtag_demo.tcl` | Vivado Hardware Manager script that verifies `DBG_CFGINFO` and starts a live PIO square wave on `pio_gpio_io[0]`. |

## Quickstart

1. **Generate the PeakRDL CSR RTL first** (from the repo root):
   ```bash
   make ENV=docker csr
   ```
2. **Run portable SV simulations locally** (Verilator):
   ```bash
   make ENV=docker sim-sv
   ```
3. **Create a Vivado project** (defaults to `xc7z010clg400-1`):
   ```bash
   # Flow 1: Autonomous Hardware BIST (LED pass/fail + PIO heartbeat)
   vivado -mode batch -source fpga/zynq7000/create_bist_proj.tcl

   # Flow 2: Interactive JTAG-to-AXI PIO bring-up
   vivado -mode batch -source fpga/zynq7000/create_jtag_proj.tcl
   ```
4. Uncomment and adjust the `PACKAGE_PIN` lines in the corresponding `.xdc` for your Zynq-7010 board, run Synthesis/Implementation/Bitstream, and program the FPGA.
   - For **Flow 1**, `bist_done_o` + `bist_pass_o` light up immediately and `pio_heartbeat_o` / `pio_pmod_o[3:0]` toggle from SM0 (with `mark_debug` nets ready for Vivado ILA).
   - For **Flow 2**, open Hardware Manager and run `source fpga/zynq7000/run_jtag_demo.tcl`.
