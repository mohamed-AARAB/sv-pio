# AHB5 PIO Bring-Up Guide for Zynq-7000

This directory contains the integration wrapper, Vivado project generation TCL scripts, constraints, and JTAG-to-AXI test scripts for bringing up the RP2350-compatible PIO block (`ahb5_pio_top`) on Xilinx Zynq-7000 FPGAs.

## Prerequisites

- Xilinx Vivado (2022.1 or newer recommended)
- PeakRDL generated registers (`make csr` run from the root repository)

## Step-by-Step Bring-Up Flow

### 1. Generate CSR Headers & RTL
From the root repository directory, ensure the PeakRDL register bank is generated:
