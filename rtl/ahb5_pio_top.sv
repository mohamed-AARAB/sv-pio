// SPDX-License-Identifier: MIT
// Copyright (c) Mohamed AARAB
//
/// @file ahb5_pio_top.sv
/// @brief Top-level AHB5 peripheral wrapper for ahb5_pio.
/// @details Integrates the AHB5 subordinate interface adapter,
///          the CSR register bank (ahb5_pio_reg_top),
///          and the protocol-agnostic ahb5_pio_core module.

module ahb5_pio_top
  import ahb5_pio_pkg::*;
#(
    parameter int unsigned ADDR_W = ahb5_pio_pkg::CFG_ADDR_W,
    parameter int unsigned DATA_W = ahb5_pio_pkg::CFG_DATA_W
) (
    /// System clock (rising edge active).
    input  logic              clk_i,
    /// Active-low reset (async_low).
    input  logic              rst_ni,

    // AMBA 5 AHB Subordinate Port
    /// Subordinate select.
    input  logic              hsel_i,
    /// Transfer type (IDLE/BUSY/NONSEQ/SEQ).
    input  logic [1:0]        htrans_i,
    /// Global transfer ready input.
    input  logic              hready_i,
    /// Write enable (1=Write, 0=Read).
    input  logic              hwrite_i,
    /// Transfer size.
    input  logic [2:0]        hsize_i,
    /// Burst type.
    input  logic [2:0]        hburst_i,
    /// Protection control.
    input  logic [3:0]        hprot_i,
    /// Address bus.
    input  logic [ADDR_W-1:0] haddr_i,
    /// Write data bus.
    input  logic [DATA_W-1:0] hwdata_i,
    /// Read data bus.
    output logic [DATA_W-1:0] hrdata_o,
    /// Subordinate ready output.
    output logic              hreadyout_o,
    /// Transfer response (0=OKAY, 1=ERROR).
    output logic              hresp_o,

    // Interrupt Output
    /// Active-high masked interrupt output.
    output logic              irq_o
);

  // Internal protocol-agnostic register bus
  reg_req_t reg_req;
  reg_rsp_t reg_rsp;

  // CSR <-> Core interconnect
  logic              ctrl_enable;
  logic              ctrl_sw_rst;
  logic [DATA_W-1:0] scratch_val;
  logic              irq_en;
  logic              irq_clr;
  logic              status_busy;
  logic              irq_stat;
  logic [15:0]       tick_count;

  // ---------------------------------------------------------------------------
  // AMBA 5 AHB Subordinate Adapter
  // ---------------------------------------------------------------------------
  ahb5_pio_ahb5_if #(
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
      .reg_req_o  (reg_req),
      .reg_rsp_i  (reg_rsp)
  );

  // ---------------------------------------------------------------------------
  // Control & Status Register Bank (matches csr/ahb5_pio.rdl)
  // ---------------------------------------------------------------------------
  ahb5_pio_reg_top #(
      .ADDR_W(ADDR_W),
      .DATA_W(DATA_W)
  ) u_reg_top (
      .clk_i        (clk_i),
      .rst_ni       (rst_ni),
      .reg_req_i    (reg_req),
      .reg_rsp_o    (reg_rsp),
      .ctrl_enable_o(ctrl_enable),
      .ctrl_sw_rst_o(ctrl_sw_rst),
      .scratch_o    (scratch_val),
      .irq_en_o     (irq_en),
      .irq_clr_o    (irq_clr),
      .status_busy_i(status_busy),
      .irq_stat_i   (irq_stat),
      .tick_count_i (tick_count)
  );

  // ---------------------------------------------------------------------------
  // Protocol-Agnostic Core Logic
  // ---------------------------------------------------------------------------
  ahb5_pio_core #(
      .DATA_W(DATA_W)
  ) u_core (
      .clk_i        (clk_i),
      .rst_ni       (rst_ni),
      .ctrl_enable_i(ctrl_enable),
      .ctrl_sw_rst_i(ctrl_sw_rst),
      .scratch_i    (scratch_val),
      .irq_en_i     (irq_en),
      .irq_clr_i    (irq_clr),
      .status_busy_o(status_busy),
      .irq_stat_o   (irq_stat),
      .tick_count_o (tick_count),
      .irq_o        (irq_o)
  );

endmodule : ahb5_pio_top
