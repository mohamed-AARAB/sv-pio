// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Copyright (c) 2026 Mohamed AARAB
//
/// @file pio_axil_top.sv
/// @brief Top-level AMBA 4 AXI4-Lite subordinate wrapper for the PIO peripheral.
/// @details Pairs the AXI4-Lite bus adapter (`pio_axil_if`) with the bus-agnostic
///          PIO subsystem (`pio_subsys`: atomic aliases + PeakRDL CSR + 4-SM core).

module pio_axil_top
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

    // AMBA 4 AXI4-Lite Subordinate Port — Write Address Channel
    input  logic [ADDR_W-1:0]    awaddr_i,
    input  logic [2:0]           awprot_i,
    input  logic                 awvalid_i,
    output logic                 awready_o,

    // AMBA 4 AXI4-Lite Subordinate Port — Write Data Channel
    input  logic [DATA_W-1:0]    wdata_i,
    input  logic [BUS_STRB_W-1:0] wstrb_i,
    input  logic                 wvalid_i,
    output logic                 wready_o,

    // AMBA 4 AXI4-Lite Subordinate Port — Write Response Channel
    output logic [1:0]           bresp_o,
    output logic                 bvalid_o,
    input  logic                 bready_i,

    // AMBA 4 AXI4-Lite Subordinate Port — Read Address Channel
    input  logic [ADDR_W-1:0]    araddr_i,
    input  logic [2:0]           arprot_i,
    input  logic                 arvalid_i,
    output logic                 arready_o,

    // AMBA 4 AXI4-Lite Subordinate Port — Read Data Channel
    output logic [DATA_W-1:0]    rdata_o,
    output logic [1:0]           rresp_o,
    output logic                 rvalid_o,
    input  logic                 rready_i,

    // 32-pin PIO GPIO Interface (connect to IOBUF tristates in FPGA top)
    input  logic [NUM_GPIO-1:0]  gpio_in_i,
    output logic [NUM_GPIO-1:0]  gpio_out_o,
    output logic [NUM_GPIO-1:0]  gpio_oe_o,

    // System Interrupt Outputs (PIO IRQ0 and IRQ1)
    output logic [1:0]           irq_o
);

  // Elaboration-time parameter guards
  if (DATA_W != 32) begin : gen_bad_data_w
    $error("pio_axil_top: DATA_W (%0d) must be 32 (PIO is a 32-bit peripheral)", DATA_W);
  end
  if (ADDR_W < BUS_ADDR_W) begin : gen_bad_addr_w
    $error("pio_axil_top: ADDR_W (%0d) must be >= %0d", ADDR_W, BUS_ADDR_W);
  end

  pio_bus_req_t bus_req;
  pio_bus_rsp_t bus_rsp;

  // ---------------------------------------------------------------------------
  // AMBA 4 AXI4-Lite Subordinate Adapter
  // ---------------------------------------------------------------------------
  pio_axil_if #(
      .ADDR_W(ADDR_W),
      .DATA_W(DATA_W)
  ) u_axil_if (
      .clk_i    (clk_i),
      .rst_ni   (rst_ni),
      .awaddr_i (awaddr_i),
      .awprot_i (awprot_i),
      .awvalid_i(awvalid_i),
      .awready_o(awready_o),
      .wdata_i  (wdata_i),
      .wstrb_i  (wstrb_i),
      .wvalid_i (wvalid_i),
      .wready_o (wready_o),
      .bresp_o  (bresp_o),
      .bvalid_o (bvalid_o),
      .bready_i (bready_i),
      .araddr_i (araddr_i),
      .arprot_i (arprot_i),
      .arvalid_i(arvalid_i),
      .arready_o(arready_o),
      .rdata_o  (rdata_o),
      .rresp_o  (rresp_o),
      .rvalid_o (rvalid_o),
      .rready_i (rready_i),
      .bus_req_o(bus_req),
      .bus_rsp_i(bus_rsp)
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

endmodule : pio_axil_top
