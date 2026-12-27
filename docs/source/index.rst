==============================
ahb5_pio Hardware IP Datasheet
==============================

**VLNV:** ``moha:moha:ahb5_pio:0.1.0`` | **Bus:** AMBA® 5 AHB (32b data / 14b addr) | **ISA:** RP2350-compatible PIO v1 | **License:** Apache-2.0 WITH SHL-2.1

``ahb5_pio`` is an independent, clean-room, open-source SystemVerilog implementation of a peripheral compatible with the Programmable I/O (**PIO version 1**) instruction set and register interface documented for the Raspberry Pi® RP2350 microcontroller, wrapped with an AMBA® 5 AHB subordinate interface and PeakRDL-generated Control and Status Registers (CSRs). It is designed for deterministic, cycle-accurate I/O protocol synthesis across both FPGA and ASIC targets.

Key Features
------------

* **4 Independent State Machines (SM0–SM3):** Deterministic 16-bit RISC execution engines with independent 16.8 fractional clock dividers, zero-overhead hardware ``WRAP_TOP`` / ``WRAP_BOTTOM`` looping, and simultaneous side-set + delay execution.
* **32 × 16-bit Shared Instruction Memory (IMEM):** Single-cycle combinational fetch across all 4 state machines, written by software through ``INSTR_MEM0``–``INSTR_MEM31``.
* **4/8-Deep Joinable FIFOs:** Dedicated 4-entry TX and RX 32-bit FIFOs per state machine, dynamically joinable into an 8-entry TX or 8-entry RX FIFO (``FJOIN_TX`` / ``FJOIN_RX``) or exposed as random-access storage (``FJOIN_RX_PUT`` / ``FJOIN_RX_GET``).
* **RP2350 PIO v1-Compatible Instruction Set:** Supports all 9 PIO instructions (``JMP``, ``WAIT``, ``IN``, ``OUT``, ``PUSH``, ``PULL``, ``MOV``, ``IRQ``, ``SET``) plus PIO v1 extensions (``MOV rxfifo``, ``WAIT JMPPIN``, ``MOV PINDIRS``, ``IN_COUNT`` masking, ``STATUS_SEL=IRQ``, and ``IRQ PREV/REL/NEXT``).
* **RP2xxx-Compatible Atomic Register Aliases:** Native bus-level decoding of Normal (``+0x0000``), 2-cycle RMW XOR (``+0x1000``), 1-cycle bit-masked SET (``+0x2000``), and 1-cycle bit-masked CLR (``+0x3000``) address regions.
* **AMD Zynq™ 7000 FPGA & Sky130 ASIC Ready:** Portable hardware primitives (``rtl/prim/``), Yosys synthesis clean, and turnkey Vivado bring-up flows for Zynq-7010 (``xc7z010clg400-1``) with both autonomous Hardware BIST and JTAG-to-AXI control.

.. note::

   **Patent, Clean-Room & Non-Affiliation Notice:** ``ahb5_pio`` is an independent educational/research implementation and is not affiliated with or endorsed by Raspberry Pi Ltd, Arm Limited, or Advanced Micro Devices, Inc. Implementing a PIO-compatible subsystem may implicate third-party patents—including patents held by Raspberry Pi Ltd (e.g., US 12,730,766 B2 and EP 21830476). The Solderpad Hardware License v2.1 (``Apache-2.0 WITH SHL-2.1``) applies only to Rights and contributor-owned patents in this repository and does not grant any third-party patent rights.

   *Trademarks:* Raspberry Pi is a trademark of Raspberry Pi Ltd. Arm and AMBA are registered trademarks of Arm Limited (or its subsidiaries) in the US and/or elsewhere. AMD, Zynq, and Vivado are trademarks of Advanced Micro Devices, Inc.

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
