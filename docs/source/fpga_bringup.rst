=======================================
Verification & Zynq-7000 Bring-Up Guide
=======================================

``ahb5_pio`` ships with a complete containerized verification suite (cocotb, portable SystemVerilog, formal verification, and Yosys synthesis) alongside two turnkey Vivado FPGA bring-up flows targeting **Zynq-7000 / Zynq-7010** (``xc7z010clg400-1``).

Simulation, Formal & Synthesis Flows
------------------------------------

Before running any simulation or FPGA build, ensure the PeakRDL CSR RTL is generated:

.. code-block:: bash

   make ENV=docker csr

.. list-table:: Verification & Synthesis Make Targets
   :widths: 28 72
   :header-rows: 1

   * - Command
     - Description
   * - ``make ENV=docker sim``
     - Runs the **cocotb + Verilator** regression suite (**14 tests**, including **5 real ``pioasm`` examples** exercising UART, SPI, PWM/blink, side-set, and RP2350 v1 instructions).
   * - ``make ENV=docker sim-sv``
     - Runs portable SystemVerilog testbenches (``tb/sv/tb_ahb5_pio_portable.sv`` and ``fpga/zynq7000/tb_ahb5_pio_zynq_bist.sv`` with ``SIM_FAST=1``) in Verilator (also compatible with Vivado ``xsim``).
   * - ``make ENV=docker formal``
     - Executes formal property verification (SymbiYosys) covering AMBA 5 AHB protocol compliance, FIFO invariants, and CSR atomic alias semantics.
   * - ``make ENV=docker synth``
     - Runs **Yosys** synthesis checks to verify clean, latch-free, technology-independent RTL elaboration.

Zynq-7000 FPGA Bring-Up (``fpga/zynq7000/``)
--------------------------------------------

All Vivado scripts default to the **Zynq-7010** (``xc7z010clg400-1``) and accept ``-tclargs <part>`` to retarget other Zynq-7000 devices (e.g., Zynq-7020).

Flow 1: Autonomous On-Chip Hardware BIST
^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^

``ahb5_pio_zynq_bist.sv`` provides a self-contained, two-phase AHB5 hardware BIST requiring **no CPU, PS, or JTAG host**:

1. **Phase 1 (CSR & Loopback Check):** Reads ``DBG_CFGINFO`` to verify hardware identity (``0x1020_0404``), loads a PIO loopback program, and verifies TX-to-RX FIFO data integrity.
2. **Phase 2 (Live PIO Heartbeat):** Configures SM0 to drive a visible LED heartbeat on ``pio_heartbeat_o`` and toggling waveforms on ``pio_pmod_o[3:0]`` (with ``mark_debug`` attributes pre-attached for Vivado ILA).

Build the Vivado project:

.. code-block:: bash

   vivado -mode batch -source fpga/zynq7000/create_bist_proj.tcl

Uncomment and adapt the ``PACKAGE_PIN`` assignments in ``fpga/zynq7000/ahb5_pio_zynq_bist.xdc`` for your board, generate the bitstream, and program the FPGA. On boot, ``bist_done_o`` and ``bist_pass_o`` assert immediately while ``pio_heartbeat_o`` blinks from SM0.

Flow 2: Interactive JTAG-to-AXI Bring-Up
^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^

``ahb5_pio_zynq_wrapper.sv`` (wrapped for Vivado Block Design by ``ahb5_pio_zynq_bd_wrap.v``) connects ``ahb5_pio_top`` with ``prim_rst_sync`` and 7-series ``IOBUF`` tristate buffers to a Vivado Block Design containing ``clk_wiz`` + ``jtag_axi`` → ``axi_ahblite_bridge`` mapped at base address ``0x4000_0000``.

Build the Vivado Block Design project:

.. code-block:: bash

   vivado -mode batch -source fpga/zynq7000/create_jtag_proj.tcl

After updating ``PACKAGE_PIN`` constraints in ``fpga/zynq7000/ahb5_pio_zynq_jtag.xdc``, generating the bitstream, and programming the device, open **Vivado Hardware Manager** and run the interactive demo script:

.. code-block:: tcl

   source fpga/zynq7000/run_jtag_demo.tcl

The script reads ``DBG_CFGINFO`` over JTAG-to-AXI to confirm bus connectivity and programs SM0 to output a live square wave on ``pio_gpio_io[0]``.
