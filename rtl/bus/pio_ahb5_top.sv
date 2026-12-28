// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Copyright (c) 2026 Mohamed AARAB
//
/// @file pio_ahb5_top.sv
/// @brief Top-level AMBA 5 AHB subordinate wrapper for the PIO peripheral.
/// @details Pairs the AHB5 bus adapter (`pio_ahb5_if`) with the bus-agnostic
///          PIO subsystem (`pio_subsys`: atomic aliases + PeakRDL CSR + 4-SM core).

module pio_ahb5_top
  import pio_pkg::*;
#(
    parameter int unsigned ADDR_W         = BUS_ADDR_W,
    parameter int unsigned DATA_W         = CFG_DATA_W,
    parameter bit          ENABLE_ALIASES = 1'b1
) (
    /// System clock (rising edge active).
    input  logic                 clk_i,
    /// Active-low asynchronous reset.
    input  logic                 rst_ni,

    // AMBA 5 AHB Subordinate Port
    input  logic                 hsel_i,
    input  logic [1:0]           htrans_i,
    input  logic                 hready_i,
    input  logic                 hwrite_i,
    input  logic [2:0]           hsize_i,
    input  logic [2:0]           hburst_i,
    input  logic [3:0]           hprot_i,
    input  logic [ADDR_W-1:0]    haddr_i,
    input  logic [DATA_W-1:0]    hwdata_i,
    output logic [DATA_W-1:0]    hrdata_o,
    output logic                 hreadyout_o,
    output logic                 hresp_o,

    // 32-pin PIO GPIO Interface (connect to IOBUF tristates in FPGA top)
    input  logic [NUM_GPIO-1:0]  gpio_in_i,
    output logic [NUM_GPIO-1:0]  gpio_out_o,
    output logic [NUM_GPIO-1:0]  gpio_oe_o,

    // System Interrupt Outputs (PIO IRQ0 and IRQ1)
    output logic [1:0]           irq_o
);

  // Elaboration-time parameter guards
  if (DATA_W != 32) begin : gen_bad_data_w
    $error("pio_ahb5_top: DATA_W (%0d) must be 32 (PIO is a 32-bit peripheral)", DATA_W);
  end
  if (ADDR_W < BUS_ADDR_W) begin : gen_bad_addr_w
    $error("pio_ahb5_top: ADDR_W (%0d) must be >= %0d", ADDR_W, BUS_ADDR_W);
  end

  pio_bus_req_t bus_req;
  pio_bus_rsp_t bus_rsp;

  // ---------------------------------------------------------------------------
  // AMBA 5 AHB Subordinate Adapter
  // ---------------------------------------------------------------------------
  pio_ahb5_if #(
      .ADDR_W(ADDR_W),
      .DATA_W(DATA_W)
  ) u_ahb5_if (
      .clk_i      (clk_i),
      .rst_ni     (rst_ni),
      .hsel_i     (hsel_i),
      .htrans_i   (htrans_i),
      .hready_i   (hready_i),
      .hwrite_i   (hwrite_i),
      .hsize_i    (hsize_i),
      .hburst_i   (hburst_i),
      .hprot_i    (hprot_i),
      .haddr_i    (haddr_i),
      .hwdata_i   (hwdata_i),
      .hrdata_o   (hrdata_o),
      .hreadyout_o(hreadyout_o),
      .hresp_o    (hresp_o),
      .bus_req_o  (bus_req),
      .bus_rsp_i  (bus_rsp)
  );

  // ---------------------------------------------------------------------------
  // Bus-Agnostic PIO Subsystem (Atomic Aliases + PeakRDL CSR + 4-SM PIO Core)
  // ---------------------------------------------------------------------------
  pio_subsys #(
      .ENABLE_ALIASES(ENABLE_ALIASES)
  ) u_subsys (
      .clk_i     (clk_i),
      .rst_ni    (rst_ni),
      .bus_req_i (bus_req),
      .bus_rsp_o (bus_rsp),
      .gpio_in_i (gpio_in_i),
      .gpio_out_o(gpio_out_o),
      .gpio_oe_o (gpio_oe_o),
      .irq_o     (irq_o)
  );

endmodule : pio_ahb5_top
