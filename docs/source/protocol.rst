===================================
AMBA 5 AHB Subordinate Bus Protocol
===================================

``ahb5_pio_ahb5_if`` implements a compliant **AMBA 5 AHB** (and AHB-Lite backward-compatible) subordinate interface bridging the system bus to the PeakRDL CSR block and PIO core.

Bus Interface Specification
---------------------------

.. list-table:: AMBA 5 AHB Subordinate Parameters
   :widths: 25 25 50
   :header-rows: 1

   * - Parameter / Signal
     - Width / Value
     - Description
   * - Data Bus (``hwdata_i`` / ``hrdata_o``)
     - 32-bit
     - Little-endian 32-bit read and write data paths.
   * - Address Bus (``haddr_i``)
     - 14-bit (``[13:0]``)
     - ``[13:12]`` selects the RP2xxx atomic alias region; ``[11:0]`` selects the 4 KB CSR register offset.
   * - Transfer Size (``hsize_i``)
     - 3-bit (Byte / Half / Word)
     - Supports 8-bit (``3'b000``), 16-bit (``3'b001``), and 32-bit (``3'b010``) transfers via byte-lane strobe generation. Sizes > 32-bit return an ``ERROR`` response.
   * - Transfer Type (``htrans_i``)
     - 2-bit
     - ``IDLE`` (``2'b00``) and ``BUSY`` (``2'b01``) complete with zero wait states and ``OKAY``; ``NONSEQ`` (``2'b10``) and ``SEQ`` (``2'b11``) trigger CSR/core accesses.
   * - Wait States (``hreadyout_o``)
     - 0 or 1 cycle
     - Normal reads/writes, SET, and CLR complete with **0 wait states**. Atomic XOR writes insert **1 wait state** (2-cycle RMW).
   * - Error Response (``hresp_o``)
     - 2-cycle ``ERROR``
     - Asserted on unmapped CSR addresses, illegal ``HSIZE`` (> 32-bit), or unsupported bus accesses, following the AMBA 5 AHB two-cycle error handshake (``hresp_o=1`` with ``hreadyout_o=0``, followed by ``hresp_o=1`` with ``hreadyout_o=1``).

14-Bit Address Decoding & RP2xxx Atomic Aliases
-----------------------------------------------

Bits ``haddr_i[13:12]`` decode the four RP2xxx-compatible atomic register alias regions without duplicating CSR storage:

.. list-table:: Address Alias Decoding (``haddr_i[13:12]``)
   :widths: 15 18 22 45
   :header-rows: 1

   * - ``haddr_i[13:12]``
     - Offset Base
     - Operation
     - Bus & Hardware Behavior
   * - ``2'b00``
     - ``+0x0000``
     - **Normal** Read / Write
     - 0 wait states. Byte/halfword/word write strobes derived from ``hsize_i`` and ``haddr_i[1:0]``.
   * - ``2'b01``
     - ``+0x1000``
     - **Atomic XOR** (2-cycle RMW)
     - 1 wait state (``hreadyout_o=0`` in data cycle 1). Reads current register value, computes ``old ^ hwdata_i``, and writes back in cycle 2.
   * - ``2'b10``
     - ``+0x2000``
     - **Atomic SET** (1-cycle bit-masked)
     - 0 wait states. Drives ``wr_biten = hwdata_i & byte_mask`` and ``wr_data = 32'hFFFF_FFFF`` directly to the CSR block.
   * - ``2'b11``
     - ``+0x3000``
     - **Atomic CLR** (1-cycle bit-masked)
     - 0 wait states. Drives ``wr_biten = hwdata_i & byte_mask`` and ``wr_data = 32'h0000_0000`` directly to the CSR block.

.. note::
   For ``external`` side-effect registers (such as ``TXF0``–``TXF3``, ``INSTR_MEM``, and ``SMx_INSTR``), normal writes (``+0x0000``) should be used. Reads to any alias region return the standard register value with zero wait states.

Timing Diagrams
---------------

Zero-Wait-State AHB5 Write & Read
^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^

The diagram below illustrates back-to-back zero-wait-state transfers: a 32-bit write to ``TXF0`` (``0x0010``) immediately followed by a 32-bit read from ``DBG_CFGINFO`` (``0x0044``).

.. wavedrom::

   {
     "config": { "hscale": 2 },
     "signal": [
       { "name": "clk_i",       "wave": "p......" },
       { "name": "hsel_i",      "wave": "01.0..." },
       { "name": "htrans_i",    "wave": "2332...", "data": ["IDLE", "NSEQ", "NSEQ", "IDLE"] },
       { "name": "hwrite_i",    "wave": "010...." },
       { "name": "hsize_i",     "wave": "x2.x...", "data": ["WORD (32b)"] },
       { "name": "haddr_i",     "wave": "x45x...", "data": ["0x010 TXF0", "0x044 CFG"] },
       { "name": "hwdata_i",    "wave": "xx4x...", "data": ["CAFEBABE"] },
       { "name": "hrdata_o",    "wave": "xxx5x..", "data": ["10200404"] },
       { "name": "hreadyout_o", "wave": "1......" },
       { "name": "hresp_o",     "wave": "0......" }
     ],
     "head": {
       "text": "Zero-Wait-State AHB5 Write (TXF0) and Read (DBG_CFGINFO)"
     }
   }

2-Cycle Atomic XOR and 2-Cycle ERROR Response
^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^

The diagram below shows a 2-cycle atomic XOR write to ``CTRL`` (``0x1000`` = ``+0x1000`` alias) inserting one wait state on ``hreadyout_o``, followed by an unmapped register access (``0x0FFC``) triggering the standard AMBA 5 AHB two-cycle ``ERROR`` response.

.. wavedrom::

   {
     "config": { "hscale": 2 },
     "signal": [
       { "name": "clk_i",       "wave": "p........" },
       { "name": "hsel_i",      "wave": "01...0..." },
       { "name": "htrans_i",    "wave": "23.3.2...", "data": ["IDLE", "NSEQ", "NSEQ", "IDLE"] },
       { "name": "hwrite_i",    "wave": "01.0....." },
       { "name": "haddr_i",     "wave": "x4.5.x...", "data": ["0x1000 CTRL^", "0x0FFC UNMAP"] },
       { "name": "hwdata_i",    "wave": "xx4.x....", "data": ["0x0000_0001"] },
       { "name": "hreadyout_o", "wave": "1.0101..." },
       { "name": "hresp_o",     "wave": "0...1.0.." }
     ],
     "head": {
       "text": "Atomic XOR (1 Wait State) followed by 2-Cycle AHB5 ERROR Response"
     }
   }
