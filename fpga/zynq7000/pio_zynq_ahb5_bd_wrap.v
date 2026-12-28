// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Copyright (c) Mohamed AARAB
//
// Thin Verilog-2001 wrapper around pio_zynq_ahb5_wrapper.sv so Vivado IP
// Integrator (Block Design `create_bd_cell -type module`) can instantiate it
// directly (Vivado BD does not accept SystemVerilog top modules natively).

module pio_zynq_ahb5_bd_wrap #(
    parameter integer NUM_PINS = 16,
    parameter integer ADDR_W   = 14
) (
    input  wire                clk_i,
    input  wire                rst_ni,
    input  wire                s_ahb_hsel_i,
    input  wire [ADDR_W-1:0]   s_ahb_haddr_i,
    input  wire [1:0]          s_ahb_htrans_i,
    input  wire                s_ahb_hwrite_i,
    input  wire [2:0]          s_ahb_hsize_i,
    input  wire [2:0]          s_ahb_hburst_i,
    input  wire [3:0]          s_ahb_hprot_i,
    input  wire [31:0]         s_ahb_hwdata_i,
    input  wire                s_ahb_hready_in_i,
    output wire [31:0]         s_ahb_hrdata_o,
    output wire                s_ahb_hready_out_o,
    output wire                s_ahb_hresp_o,
    inout  wire [NUM_PINS-1:0] pio_gpio_io,
    output wire [1:0]          irq_o
);

  pio_zynq_ahb5_wrapper #(
      .NUM_PINS(NUM_PINS),
      .ADDR_W  (ADDR_W)
  ) u_sv_wrap (
      .clk_i             (clk_i),
      .rst_ni            (rst_ni),
      .s_ahb_hsel_i      (s_ahb_hsel_i),
      .s_ahb_haddr_i     (s_ahb_haddr_i),
      .s_ahb_htrans_i    (s_ahb_htrans_i),
      .s_ahb_hwrite_i    (s_ahb_hwrite_i),
      .s_ahb_hsize_i     (s_ahb_hsize_i),
      .s_ahb_hburst_i    (s_ahb_hburst_i),
      .s_ahb_hprot_i     (s_ahb_hprot_i),
      .s_ahb_hwdata_i    (s_ahb_hwdata_i),
      .s_ahb_hready_in_i (s_ahb_hready_in_i),
      .s_ahb_hrdata_o    (s_ahb_hrdata_o),
      .s_ahb_hready_out_o(s_ahb_hready_out_o),
      .s_ahb_hresp_o     (s_ahb_hresp_o),
      .pio_gpio_io       (pio_gpio_io),
      .irq_o             (irq_o)
  );

endmodule
