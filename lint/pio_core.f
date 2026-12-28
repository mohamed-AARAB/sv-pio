# Bus-agnostic core SystemVerilog filelist for moha:periph:pio
# Included by bus-specific filelists (lint/bus_<bus>.f).

csr/generated/rtl/pio_csr_pkg.sv
csr/generated/rtl/pio_csr.sv
rtl/pio_pkg.sv
rtl/prim/prim_clock_gating.sv
rtl/prim/prim_rst_sync.sv
rtl/prim/prim_cdc_2ff.sv
rtl/prim/prim_sram_1p.sv
rtl/pio_clkdiv.sv
rtl/pio_imem.sv
rtl/pio_fifo.sv
rtl/pio_sm.sv
rtl/pio_core.sv
rtl/pio_atomic_if.sv
rtl/pio_subsys.sv
