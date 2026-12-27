==============================
ahb5_pio Hardware IP Datasheet
==============================

**VLNV:** ``moha:moha:ahb5_pio:0.1.0`` | **Bus:** AMBA 5 AHB (32b data / 14b addr) | **ISA:** RP2350 PIO v1 | **License:** MIT

``ahb5_pio`` is a clean-room, open-source SystemVerilog implementation of the Raspberry Pi RP2350 Programmable I/O (**PIO version 1**) peripheral, wrapped with an AMBA 5 AHB subordinate interface and PeakRDL-generated Control and Status Registers (CSRs). It is designed for deterministic, cycle-accurate I/O protocol synthesis across both FPGA and ASIC targets.

Key Features
------------

* **4 Independent State Machines (SM0–SM3):** Deterministic 16-bit RISC execution engines with independent 16.8 fractional clock dividers, zero-overhead hardware ``WRAP_TOP`` / ``WRAP_BOTTOM`` looping, and simultaneous side-set + delay execution.
* **32 × 16-bit Shared Instruction Memory (IMEM):** Single-cycle combinational fetch across all 4 state machines, written by software through ``INSTR_MEM0``–``INSTR_MEM31``.
* **4/8-Deep Joinable FIFOs:** Dedicated 4-entry TX and RX 32-bit FIFOs per state machine, dynamically joinable into an 8-entry TX or 8-entry RX FIFO (``FJOIN_TX`` / ``FJOIN_RX``) or exposed as random-access storage (``FJOIN_RX_PUT`` / ``FJOIN_RX_GET``).
* **Full RP2350 PIO v1 ISA:** Supports all 9 PIO instructions (``JMP``, ``WAIT``, ``IN``, ``OUT``, ``PUSH``, ``PULL``, ``MOV``, ``IRQ``, ``SET``) plus RP2350 v1 extensions (``MOV rxfifo``, ``WAIT JMPPIN``, ``MOV PINDIRS``, ``IN_COUNT`` masking, ``STATUS_SEL=IRQ``, and ``IRQ PREV/REL/NEXT``).
* **RP2xxx Atomic Register Aliases:** Native bus-level decoding of Normal (``+0x0000``), 2-cycle RMW XOR (``+0x1000``), 1-cycle bit-masked SET (``+0x2000``), and 1-cycle bit-masked CLR (``+0x3000``) address regions.
* **Zynq-7000 FPGA & Sky130 ASIC Ready:** Portable hardware primitives (``rtl/prim/``), Yosys synthesis clean, and turnkey Vivado bring-up flows for Zynq-7010 (``xc7z010clg400-1``) with both autonomous Hardware BIST and JTAG-to-AXI control.

Documentation Contents
----------------------

.. toctree::
   :maxdepth: 2
   :caption: Datasheet Sections

   architecture
   protocol
   pio_isa
   registers
   rtl_api
   fpga_bringup
