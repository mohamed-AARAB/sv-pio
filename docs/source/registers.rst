============================
CSR & Register Map Reference
============================

The ``ahb5_pio`` register map is defined in SystemRDL 2.0 (``csr/ahb5_pio.rdl``) and mirrors the Raspberry Pi RP2350 PIO register layout (``hardware/regs/pio.h``) so existing ``pico-sdk`` drivers and offsets work unmodified.

Atomic Alias Regions
--------------------

Every register in the 4 KB CSR space (``0x000``–``0xFFF``) is accessible through four 4 KB address windows decoded by ``haddr_i[13:12]``:

.. list-table:: RP2xxx Atomic Alias Address Map
   :widths: 20 20 20 40
   :header-rows: 1

   * - Address Range
     - Alias Offset
     - Mode
     - Semantics
   * - ``0x0000`` – ``0x0FFF``
     - ``+0x0000``
     - Normal
     - Standard read / write (0 wait states).
   * - ``0x1000`` – ``0x1FFF``
     - ``+0x1000``
     - Atomic XOR
     - 2-cycle RMW: ``reg <= reg ^ wdata`` (1 wait state).
   * - ``0x2000`` – ``0x2FFF``
     - ``+0x2000``
     - Atomic SET
     - 1-cycle bit-masked: ``reg <= reg | wdata`` (0 wait states).
   * - ``0x3000`` – ``0x3FFF``
     - ``+0x3000``
     - Atomic CLR
     - 1-cycle bit-masked: ``reg <= reg & ~wdata`` (0 wait states).

Register Map Summary
--------------------

.. list-table:: ahb5_pio Register Map (Offsets ``0x000`` – ``0x184``)
   :widths: 15 22 10 15 38
   :header-rows: 1

   * - Offset
     - Register Name
     - Access
     - Reset Value
     - Description
   * - ``0x000``
     - ``CTRL``
     - RW
     - ``0x0000_0000``
     - ``SM_ENABLE[3:0]``, self-clearing ``SM_RESTART[7:4]``, ``CLKDIV_RESTART[11:8]``, and ``NEXTPREV`` masks ``[26:16]``.
   * - ``0x004``
     - ``FSTAT``
     - RO
     - ``0x0F00_0F00``
     - FIFO status flags: ``RXFULL[3:0]``, ``RXEMPTY[11:8]``, ``TXFULL[19:16]``, ``TXEMPTY[27:24]``.
   * - ``0x008``
     - ``FDEBUG``
     - W1C
     - ``0x0000_0000``
     - Sticky FIFO debug flags: ``RXSTALL[3:0]``, ``RXUNDER[11:8]``, ``TXOVER[19:16]``, ``TXSTALL[27:24]``.
   * - ``0x00C``
     - ``FLEVEL``
     - RO
     - ``0x0000_0000``
     - Current 4-bit occupancy levels for ``TX0..3`` and ``RX0..3``.
   * - ``0x010``–``0x01C``
     - ``TXF0`` – ``TXF3``
     - WO
     - ``—``
     - Direct write ports pushing 32-bit words into SM0–SM3 TX FIFOs.
   * - ``0x020``–``0x02C``
     - ``RXF0`` – ``RXF3``
     - RO
     - ``—``
     - Direct read ports popping 32-bit words from SM0–SM3 RX FIFOs.
   * - ``0x030``
     - ``IRQ``
     - W1C
     - ``0x0000_0000``
     - State machine IRQ flags ``[7:0]`` (write 1 to clear).
   * - ``0x034``
     - ``IRQ_FORCE``
     - WO
     - ``0x0000_0000``
     - Force-set state machine IRQ flags ``[7:0]``.
   * - ``0x038``
     - ``INPUT_SYNC_BYPASS``
     - RW
     - ``0x0000_0000``
     - Per-GPIO 2-FF input synchronizer bypass mask ``[31:0]`` (``1`` = bypass).
   * - ``0x03C``
     - ``DBG_PADOUT``
     - RO
     - ``0x0000_0000``
     - Current GPIO output values driven by the PIO block.
   * - ``0x040``
     - ``DBG_PADOE``
     - RO
     - ``0x0000_0000``
     - Current GPIO output-enable values driven by the PIO block.
   * - ``0x044``
     - ``DBG_CFGINFO``
     - RO
     - ``0x1020_0404``
     - Hardware config: ``FIFO_DEPTH=4``, ``SM_COUNT=4``, ``IMEM_SIZE=32``, ``VERSION=1`` (RP2350).
   * - ``0x048``–``0x0C4``
     - ``INSTR_MEM0`` – ``INSTR_MEM31``
     - WO
     - ``—``
     - Write-only 16-bit instruction memory slots ``[15:0]`` (32 entries, stride ``0x4``).
   * - ``0x0C8`` + ``n*0x18``
     - ``SMn_CLKDIV`` (``n=0..3``)
     - RW
     - ``0x0001_0000``
     - Fractional clock divisor: ``INT[31:16]`` (0 = 65536), ``FRAC[15:8]``.
   * - ``0x0CC`` + ``n*0x18``
     - ``SMn_EXECCTRL`` (``n=0..3``)
     - RW / RO
     - ``0x0001_F000``
     - ``STATUS_N``, ``STATUS_SEL``, ``WRAP_BOTTOM``, ``WRAP_TOP`` (``0x1F``), ``OUT_STICKY``, ``INLINE_OUT_EN``, ``JMP_PIN``, ``SIDE_PINDIR``, ``SIDE_EN``, ``EXEC_STALLED`` (RO).
   * - ``0x0D0`` + ``n*0x18``
     - ``SMn_SHIFTCTRL`` (``n=0..3``)
     - RW
     - ``0x000C_0000``
     - ``IN_COUNT``, ``FJOIN_RX_GET/PUT``, ``AUTOPUSH/PULL``, ``IN/OUT_SHIFTDIR`` (default right), ``PUSH/PULL_THRESH``, ``FJOIN_TX/RX``.
   * - ``0x0D4`` + ``n*0x18``
     - ``SMn_ADDR`` (``n=0..3``)
     - RO
     - ``0x0000_0000``
     - Current 5-bit program counter ``ADDR[4:0]`` of state machine ``n``.
   * - ``0x0D8`` + ``n*0x18``
     - ``SMn_INSTR`` (``n=0..3``)
     - RW
     - ``0x0000_0000``
     - Read: instruction at current PC. Write: force immediate execution of ``INSTR[15:0]``.
   * - ``0x0DC`` + ``n*0x18``
     - ``SMn_PINCTRL`` (``n=0..3``)
     - RW
     - ``0x1400_0000``
     - Pin bases (``OUT``, ``SET``, ``SIDESET``, ``IN``) and counts (``OUT_COUNT``, ``SET_COUNT=5``, ``SIDESET_COUNT``).
   * - ``0x128``–``0x164``
     - ``RXF_PUTGET[0..15]``
     - RW
     - ``0x0000_0000``
     - RP2350 random-access RX FIFO storage (``RXFx_PUTGETy``, index ``x*4 + y``).
   * - ``0x168``
     - ``GPIOBASE``
     - RW
     - ``0x0000_0000``
     - RP2350 GPIO window base bit ``[4]`` (for 48-GPIO packages).
   * - ``0x16C``
     - ``INTR``
     - RO
     - ``0x0000_0000``
     - Raw interrupt status: ``RXNEMPTY[3:0]``, ``TXNFULL[7:4]``, ``SM[15:8]``.
   * - ``0x170``
     - ``IRQ0_INTE``
     - RW
     - ``0x0000_0000``
     - Interrupt enable mask for host interrupt line ``irq0_o``.
   * - ``0x174``
     - ``IRQ0_INTF``
     - RW
     - ``0x0000_0000``
     - Software interrupt force mask for ``irq0_o``.
   * - ``0x178``
     - ``IRQ0_INTS``
     - RO
     - ``0x0000_0000``
     - Masked and forced interrupt status for ``irq0_o``.
   * - ``0x17C``
     - ``IRQ1_INTE``
     - RW
     - ``0x0000_0000``
     - Interrupt enable mask for host interrupt line ``irq1_o``.
   * - ``0x180``
     - ``IRQ1_INTF``
     - RW
     - ``0x0000_0000``
     - Software interrupt force mask for ``irq1_o``.
   * - ``0x184``
     - ``IRQ1_INTS``
     - RO
     - ``0x0000_0000``
     - Masked and forced interrupt status for ``irq1_o``.

Regenerating PeakRDL Artifacts
------------------------------

The SystemVerilog register block, C header definitions, and standalone interactive HTML register documentation are generated directly from ``csr/ahb5_pio.rdl`` using PeakRDL:

.. code-block:: bash

   make ENV=docker csr

This regenerates the PeakRDL RTL package/module, C headers, and HTML register reference in a single reproducible Docker step.
