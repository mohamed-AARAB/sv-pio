=============================
RTL Module & Package API
=============================

This section documents every SystemVerilog package, RTL module, portable hardware primitive, and Zynq-7000 FPGA wrapper in the ``ahb5_pio`` repository. Module ports and parameters are extracted directly from the SystemVerilog sources via Doxygen and Breathe.

Package
-------

``ahb5_pio_pkg``
^^^^^^^^^^^^^^^^

.. doxygennamespace:: ahb5_pio_pkg
   :members:

Top-Level & Bus Interface
-------------------------

``ahb5_pio_top``
^^^^^^^^^^^^^^^^

.. image:: _static/diagrams/ahb5_pio_top.svg
   :alt: ahb5_pio_top block symbol
   :align: center

.. doxygenstruct:: ahb5_pio_top
   :members:

``ahb5_pio_ahb5_if``
^^^^^^^^^^^^^^^^^^^^

.. image:: _static/diagrams/ahb5_pio_ahb5_if.svg
   :alt: ahb5_pio_ahb5_if block symbol
   :align: center

.. doxygenstruct:: ahb5_pio_ahb5_if
   :members:

``ahb5_pio_core``
^^^^^^^^^^^^^^^^^

.. image:: _static/diagrams/ahb5_pio_core.svg
   :alt: ahb5_pio_core block symbol
   :align: center

.. doxygenstruct:: ahb5_pio_core
   :members:

PIO Engine Submodules
---------------------

``pio_sm``
^^^^^^^^^^

.. image:: _static/diagrams/pio_sm.svg
   :alt: pio_sm block symbol
   :align: center

.. doxygenstruct:: pio_sm
   :members:

``pio_fifo``
^^^^^^^^^^^^

.. image:: _static/diagrams/pio_fifo.svg
   :alt: pio_fifo block symbol
   :align: center

.. doxygenstruct:: pio_fifo
   :members:

``pio_clkdiv``
^^^^^^^^^^^^^^

.. image:: _static/diagrams/pio_clkdiv.svg
   :alt: pio_clkdiv block symbol
   :align: center

.. doxygenstruct:: pio_clkdiv
   :members:

``pio_imem``
^^^^^^^^^^^^

.. image:: _static/diagrams/pio_imem.svg
   :alt: pio_imem block symbol
   :align: center

.. doxygenstruct:: pio_imem
   :members:

Portable Hardware Primitives (``rtl/prim/``)
--------------------------------------------

``prim_cdc_2ff``
^^^^^^^^^^^^^^^^

.. doxygenstruct:: prim_cdc_2ff
   :members:

``prim_rst_sync``
^^^^^^^^^^^^^^^^^

.. doxygenstruct:: prim_rst_sync
   :members:

``prim_clock_gating``
^^^^^^^^^^^^^^^^^^^^^

.. doxygenstruct:: prim_clock_gating
   :members:

``prim_sram_1p``
^^^^^^^^^^^^^^^^

.. doxygenstruct:: prim_sram_1p
   :members:

Zynq-7000 FPGA Wrappers (``fpga/zynq7000/``)
--------------------------------------------

``ahb5_pio_zynq_wrapper``
^^^^^^^^^^^^^^^^^^^^^^^^^

.. image:: _static/diagrams/ahb5_pio_zynq_wrapper.svg
   :alt: ahb5_pio_zynq_wrapper block symbol
   :align: center

.. doxygenstruct:: ahb5_pio_zynq_wrapper
   :members:

``ahb5_pio_zynq_bist``
^^^^^^^^^^^^^^^^^^^^^^

.. image:: _static/diagrams/ahb5_pio_zynq_bist.svg
   :alt: ahb5_pio_zynq_bist block symbol
   :align: center

.. doxygenstruct:: ahb5_pio_zynq_bist
   :members:
