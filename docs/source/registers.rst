Control & Status Registers (PeakRDL)
====================================

The authoritative register map lives in ``csr/ahb5_pio.rdl`` (SystemRDL 2.0).

Run ``make csr`` to regenerate:

* ``csr/generated/include/ahb5_pio_regs.h`` — C firmware header (parsed by Doxygen + Breathe)
* ``csr/generated/docs/ahb5_pio_regs.md`` — Markdown register tables
* ``csr/generated/docs/html/`` — Interactive HTML register documentation
* ``csr/generated/rtl/`` — PeakRDL SystemVerilog regblock

Register Offset Summary
-----------------------

.. list-table:: ahb5_pio Register Map
   :header-rows: 1
   :widths: 15 20 15 50

   * - Offset
     - Register
     - Access
     - Description
   * - ``0x00``
     - ``ID``
     - RO
     - Fixed IP identification tag (``0x56495001``)
   * - ``0x04``
     - ``VERSION``
     - RO
     - Semantic version ``{major[7:0], minor[7:0], patch[15:0]}``
   * - ``0x08``
     - ``CTRL``
     - RW / WO
     - ``[0]`` ENABLE, ``[1]`` SW_RST (self-clearing pulse)
   * - ``0x0C``
     - ``STATUS``
     - RO
     - ``[0]`` BUSY, ``[31:16]`` TICK_COUNT
   * - ``0x10``
     - ``SCRATCH``
     - RW
     - General-purpose 32-bit test register
   * - ``0x14``
     - ``IRQ_EN``
     - RW
     - ``[0]`` TICK_OVF_EN interrupt mask
   * - ``0x18``
     - ``IRQ_STAT``
     - RW1C
     - ``[0]`` TICK_OVF pending flag (write 1 to clear)
