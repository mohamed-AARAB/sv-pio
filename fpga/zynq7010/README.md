# AHB5 PIO Zynq-7010 Hardware BIST & Portable Simulation Guide

This directory contains the portable testbench and synthesizable Zynq-7010 Built-In Self-Test (BIST) infrastructure for the RP2350-compatible PIO block (`ahb5_pio`).

---

## 1. Running Portable SV Simulations (Verilator / Vivado xsim)

You can run the comprehensive self-checking portable testbench (`tb/sv/tb_ahb5_pio_portable.sv`) and the hardware BIST testbench (`tb_zynq7010_bist.sv`) across simulators without UVM or Python dependencies.

### Using Verilator
