// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Copyright (c) Mohamed AARAB
//
/// @file ahb5_pio_zynq_wrapper.sv
/// @brief Synthesizable SystemVerilog wrapper for ahb5_pio_top targeting Zynq-7000 / generic FPGA.

module ahb5_pio_zynq_wrapper
  import ahb5_pio_pkg::*;
#(
    parameter int unsigned NUM_PINS = 16,
    parameter int unsigned ADDR_W   = 14
) (
    input  logic                 clk_i,
    input  logic                 rst_ni,

    // Vivado axi_ahblite_bridge compatible AHB-Lite subordinate ports
    input  logic                 s_ahb_hsel_i,
    input  logic [ADDR_W-1:0]    s_ahb_haddr_i,
    input  logic [1:0]           s_ahb_htrans_i,
    input  logic                 s_ahb_hwrite_i,
    input  logic [2:0]           s_ahb_hsize_i,
    input  logic [2:0]           s_ahb_hburst_i,
    input  logic [3:0]           s_ahb_hprot_i,
    input  logic [31:0]          s_ahb_hwdata_i,
    input  logic                 s_ahb_hready_in_i,
    output logic [31:0]          s_ahb_hrdata_o,
    output logic                 s_ahb_hready_out_o,
    output logic                 s_ahb_hresp_o,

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
      .clk_i       (clk_i),
      .rst_ni      (rst_ni),
      .scan_mode_i (1'b0),
      .rst_no      (rst_n_sync)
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

  // Tie off unused upper GPIO inputs, sink unused outputs
  always_comb begin
    gpio_in_full = '0;
    gpio_in_full[NUM_PINS-1:0] = gpio_in_pins;
  end

  // Unused upper outputs sink
  logic [31:NUM_PINS] unused_gpio_out;
  logic [31:NUM_PINS] unused_gpio_oe;
  assign unused_gpio_out = gpio_out_full[31:NUM_PINS];
  assign unused_gpio_oe  = gpio_oe_full[31:NUM_PINS];

  // Instantiate AHB5 PIO Top
  ahb5_pio_top #(
      .ADDR_W(ADDR_W),
      .DATA_W(32)
  ) u_ahb5_pio_top (
      .clk_i      (clk_i),
      .rst_ni     (rst_n_sync),
      .hsel_i     (s_ahb_hsel_i),
      .htrans_i   (s_ahb_htrans_i),
      .hready_i   (s_ahb_hready_in_i),
      .hwrite_i   (s_ahb_hwrite_i),
      .hsize_i    (s_ahb_hsize_i),
      .hburst_i   (s_ahb_hburst_i),
      .hprot_i    (s_ahb_hprot_i),
      .haddr_i    (s_ahb_haddr_i),
      .hwdata_i   (s_ahb_hwdata_i),
      .hrdata_o   (s_ahb_hrdata_o),
      .hreadyout_o(s_ahb_hready_out_o),
      .hresp_o    (s_ahb_hresp_o),
      .gpio_in_i  (gpio_in_full),
      .gpio_out_o (gpio_out_full),
      .gpio_oe_o  (gpio_oe_full),
      .irq_o      (irq_o)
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
    assign pio_gpio_io[i] = gpio_oe_pins[i] ? gpio_out_pins[i] : 1'bz;
    assign gpio_in_pins[i] = pio_gpio_io[i];
`endif
  end

  // Lint warning suppression for unused signals if any
  logic _unused_ok;
  assign _unused_ok = &{1'b0, unused_gpio_out, unused_gpio_oe, s_ahb_hburst_i, s_ahb_hprot_i};

endmodule : ahb5_pio_zynq_wrapper
