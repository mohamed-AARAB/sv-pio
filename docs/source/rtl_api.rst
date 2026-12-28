=============================
RTL Module & Package API
=============================

This section documents every SystemVerilog package, RTL module, portable hardware primitive, and Zynq-7000 FPGA wrapper in the ``ahb5_pio`` repository. Module ports and parameters are extracted directly from the SystemVerilog sources via Doxygen and Breathe.

Package
-------

``pio_pkg``
^^^^^^^^^^^^^^^^

.. doxygennamespace:: pio_pkg
   :members:

Top-Level & Bus Interface
-------------------------

``pio_ahb5_top``
^^^^^^^^^^^^^^^^

.. image:: _static/diagrams/pio_ahb5_top.svg
   :alt: pio_ahb5_top block symbol
   :align: center

.. doxygenstruct:: pio_ahb5_top
   :members:

``pio_ahb5_if``
^^^^^^^^^^^^^^^^^^^^

.. image:: _static/diagrams/pio_ahb5_if.svg
   :alt: pio_ahb5_if block symbol
   :align: center

.. doxygenstruct:: pio_ahb5_if
   :members:

``pio_axil_top``
^^^^^^^^^^^^^^^^

.. image:: _static/diagrams/pio_axil_top.svg
   :alt: pio_axil_top block symbol
   :align: center

.. doxygenstruct:: pio_axil_top
   :members:

``pio_axil_if``
^^^^^^^^^^^^^^^

.. image:: _static/diagrams/pio_axil_if.svg
   :alt: pio_axil_if block symbol
   :align: center

.. doxygenstruct:: pio_axil_if
   :members:

Bus-Agnostic Subsystem
----------------------

``pio_subsys``
^^^^^^^^^^^^^^

.. image:: _static/diagrams/pio_subsys.svg
   :alt: pio_subsys block symbol
   :align: center

.. doxygenstruct:: pio_subsys
   :members:

``pio_atomic_if``
^^^^^^^^^^^^^^^^^

.. image:: _static/diagrams/pio_atomic_if.svg
   :alt: pio_atomic_if block symbol
   :align: center

.. doxygenstruct:: pio_atomic_if
   :members:

``pio_core``
^^^^^^^^^^^^^^^^^

.. image:: _static/diagrams/pio_core.svg
   :alt: pio_core block symbol
   :align: center

.. doxygenstruct:: pio_core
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

``pio_zynq_ahb5_wrapper``
^^^^^^^^^^^^^^^^^^^^^^^^^

.. image:: _static/diagrams/pio_zynq_ahb5_wrapper.svg
   :alt: pio_zynq_ahb5_wrapper block symbol
   :align: center

.. doxygenstruct:: pio_zynq_ahb5_wrapper
   :members:

``pio_zynq_ahb5_bist``
^^^^^^^^^^^^^^^^^^^^^^

.. image:: _static/diagrams/pio_zynq_ahb5_bist.svg
   :alt: pio_zynq_ahb5_bist block symbol
   :align: center

.. doxygenstruct:: pio_zynq_ahb5_bist
   :members:

``pio_zynq_axil_wrapper``
^^^^^^^^^^^^^^^^^^^^^^^^^

.. image:: _static/diagrams/pio_zynq_axil_wrapper.svg
   :alt: pio_zynq_axil_wrapper block symbol
   :align: center

.. doxygenstruct:: pio_zynq_axil_wrapper
   :members:

``pio_zynq_axil_bist``
^^^^^^^^^^^^^^^^^^^^^^

.. image:: _static/diagrams/pio_zynq_axil_bist.svg
   :alt: pio_zynq_axil_bist block symbol
   :align: center

.. doxygenstruct:: pio_zynq_axil_bist
   :members:
