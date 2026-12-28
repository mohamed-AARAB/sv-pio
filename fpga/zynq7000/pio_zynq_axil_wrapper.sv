// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Copyright (c) 2026 Mohamed AARAB
//
/// @file pio_zynq_axil_wrapper.sv
/// @brief Synthesizable SystemVerilog wrapper for pio_axil_top targeting Zynq-7000 / generic FPGA.

module pio_zynq_axil_wrapper
  import pio_pkg::*;
#(
    parameter int unsigned NUM_PINS = 16,
    parameter int unsigned ADDR_W   = 14
) (
    input  logic                 clk_i,
    input  logic                 rst_ni,

    // Vivado-standard AMBA 4 AXI4-Lite subordinate ports
    input  logic [ADDR_W-1:0]    s_axi_awaddr,
    input  logic [2:0]           s_axi_awprot,
    input  logic                 s_axi_awvalid,
    output logic                 s_axi_awready,

    input  logic [31:0]          s_axi_wdata,
    input  logic [3:0]           s_axi_wstrb,
    input  logic                 s_axi_wvalid,
    output logic                 s_axi_wready,

    output logic [1:0]           s_axi_bresp,
    output logic                 s_axi_bvalid,
    input  logic                 s_axi_bready,

    input  logic [ADDR_W-1:0]    s_axi_araddr,
    input  logic [2:0]           s_axi_arprot,
    input  logic                 s_axi_arvalid,
    output logic                 s_axi_arready,

    output logic [31:0]          s_axi_rdata,
    output logic [1:0]           s_axi_rresp,
    output logic                 s_axi_rvalid,
    input  logic                 s_axi_rready,

    // Bidirectional GPIO pins
    inout  wire  [NUM_PINS-1:0]  pio_gpio_io,

    // System Interrupts
    output logic [1:0]           irq_o
);

  // Internal synchronized reset
  logic rst_n_sync;
  prim_rst_sync #(
      .STAGES(2)
  ) u_rst_sync (
      .clk_i      (clk_i),
      .rst_ni     (rst_ni),
      .scan_mode_i(1'b0),
      .rst_no     (rst_n_sync)
  );

  // Internal GPIO wires for top level
  logic [NUM_GPIO-1:0] gpio_in_full;
  logic [NUM_GPIO-1:0] gpio_out_full;
  logic [NUM_GPIO-1:0] gpio_oe_full;

  logic [NUM_PINS-1:0] gpio_in_pins;
  logic [NUM_PINS-1:0] gpio_out_pins;
  logic [NUM_PINS-1:0] gpio_oe_pins;

  assign gpio_out_pins = gpio_out_full[NUM_PINS-1:0];
  assign gpio_oe_pins  = gpio_oe_full[NUM_PINS-1:0];

  // Tie off unused upper GPIO inputs
  always_comb begin
    gpio_in_full = '0;
    gpio_in_full[NUM_PINS-1:0] = gpio_in_pins;
  end

  // Unused upper outputs sink
  logic [31:NUM_PINS] unused_gpio_out;
  logic [31:NUM_PINS] unused_gpio_oe;
  assign unused_gpio_out = gpio_out_full[31:NUM_PINS];
  assign unused_gpio_oe  = gpio_oe_full[31:NUM_PINS];

  // Instantiate AXI4-Lite PIO Top
  pio_axil_top #(
      .ADDR_W(ADDR_W),
      .DATA_W(32)
  ) u_pio_axil_top (
      .clk_i     (clk_i),
      .rst_ni    (rst_n_sync),
      .awaddr_i  (s_axi_awaddr),
      .awprot_i  (s_axi_awprot),
      .awvalid_i (s_axi_awvalid),
      .awready_o (s_axi_awready),
      .wdata_i   (s_axi_wdata),
      .wstrb_i   (s_axi_wstrb),
      .wvalid_i  (s_axi_wvalid),
      .wready_o  (s_axi_wready),
      .bresp_o   (s_axi_bresp),
      .bvalid_o  (s_axi_bvalid),
      .bready_i  (s_axi_bready),
      .araddr_i  (s_axi_araddr),
      .arprot_i  (s_axi_arprot),
      .arvalid_i (s_axi_arvalid),
      .arready_o (s_axi_arready),
      .rdata_o   (s_axi_rdata),
      .rresp_o   (s_axi_rresp),
      .rvalid_o  (s_axi_rvalid),
      .rready_i  (s_axi_rready),
      .gpio_in_i (gpio_in_full),
      .gpio_out_o(gpio_out_full),
      .gpio_oe_o (gpio_oe_full),
      .irq_o     (irq_o)
  );

  // Bidirectional pad instantiation
  for (genvar i = 0; i < NUM_PINS; i++) begin : gen_pads
`ifdef TARGET_FPGA
    IOBUF #(
        .DRIVE(12),
        .IOSTANDARD("LVCMOS33"),
        .SLEW("SLOW")
    ) u_iobuf (
        .O  (gpio_in_pins[i]),
        .IO (pio_gpio_io[i]),
        .I  (gpio_out_pins[i]),
        .T  (~gpio_oe_pins[i])
    );
`else
    assign pio_gpio_io[i]  = gpio_oe_pins[i] ? gpio_out_pins[i] : 1'bz;
    assign gpio_in_pins[i] = pio_gpio_io[i];
`endif
  end

  // Lint warning suppression for unused signals
  logic _unused_ok;
  assign _unused_ok = &{1'b0, unused_gpio_out, unused_gpio_oe};

endmodule : pio_zynq_axil_wrapper
