AHB5 Bus Interface Protocol
===========================

``ahb5_pio_top`` exposes an AMBA 5 AHB subordinate interface with:

* **Address width**: ``12`` bits
* **Data width**: ``32`` bits (``4`` byte lanes)
* **Byte write strobes**: ``enabled``
* **Wait-state support (HREADYOUT)**: ``enabled``
* **2-cycle ERROR response (HRESP)**: ``enabled``
* **TrustZone HNONSEC**: ``disabled``

Single Write & Read Timing (Zero Wait States)
---------------------------------------------

.. wavedrom::

   {
     "signal": [
       {"name": "clk_i",       "wave": "p......"},
       {"name": "hsel_i",      "wave": "01.0..."},
       {"name": "htrans_i",    "wave": "22.2...", "data": ["IDLE", "NONSEQ", "IDLE"]},
       {"name": "hwrite_i",    "wave": "010...."},
       {"name": "haddr_i",     "wave": "x==x...", "data": ["SCRATCH", "SCRATCH"]},
       {"name": "hwdata_i",    "wave": "xx=x...", "data": ["WDATA"]},
       {"name": "hrdata_o",    "wave": "xxx=x..", "data": ["RDATA"]},
       {"name": "hreadyout_o", "wave": "1......"},
       {"name": "hresp_o",     "wave": "0......"}
     ],
     "head": {"text": "AHB5 Pipelined Write Followed by Read"}
   }

Two-Cycle ERROR Response Timing
-------------------------------

Per ARM IHI 0033C, an error drives ``HRESP=1, HREADYOUT=0`` on cycle 1 and
``HRESP=1, HREADYOUT=1`` on cycle 2.

.. wavedrom::

   {
     "signal": [
       {"name": "clk_i",       "wave": "p......"},
       {"name": "hsel_i",      "wave": "010...."},
       {"name": "htrans_i",    "wave": "222....", "data": ["IDLE", "NONSEQ", "IDLE"]},
       {"name": "haddr_i",     "wave": "x=x....", "data": ["UNMAPPED"]},
       {"name": "hreadyout_o", "wave": "1.01..."},
       {"name": "hresp_o",     "wave": "0.1.0.."}
     ],
     "head": {"text": "AHB5 2-Cycle ERROR Response"}
   }
