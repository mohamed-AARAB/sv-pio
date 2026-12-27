// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Copyright (c) Mohamed AARAB
//
/// @file ahb5_pio_top.sv
/// @brief Top-level AHB5 peripheral wrapper for the RP2350-compatible PIO block.
/// @details Integrates:
///          1. `ahb5_pio_ahb5_if` — AMBA 5 AHB subordinate adapter with RP2xxx
///             atomic register aliases (+0x1000 XOR, +0x2000 SET, +0x3000 CLR).
///          2. `ahb5_pio_csr`     — PeakRDL-generated RP2350 PIO register bank.
///          3. `ahb5_pio_core`    — Protocol-agnostic 4-SM PIO engine.

module ahb5_pio_top
  import ahb5_pio_pkg::*;
  import ahb5_pio_csr_pkg::*;
#(
    parameter int unsigned ADDR_W = 14,
    parameter int unsigned DATA_W = ahb5_pio_pkg::CFG_DATA_W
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

  // Elaboration-time parameter guards (PeakRDL CSR is 32-bit; atomic aliases need 14b addr).
  if (DATA_W != 32) begin : gen_bad_data_w
    $error("ahb5_pio_top: DATA_W (%0d) must be 32 (PIO is a 32-bit peripheral)", DATA_W);
  end
  if (ADDR_W < 14) begin : gen_bad_addr_w
    $error("ahb5_pio_top: ADDR_W (%0d) must be >= 14 to address RP2xxx atomic aliases", ADDR_W);
  end

  // Internal pulse-and-ack register bus
  reg_req_t reg_req;
  reg_rsp_t reg_rsp;

  // PeakRDL passthrough response signals
  logic        csr_stall_wr;
  logic        csr_stall_rd;
  logic        csr_rd_ack;
  logic        csr_rd_err;
  logic [31:0] csr_rd_data;
  logic        csr_wr_ack;
  logic        csr_wr_err;

  assign reg_rsp.ack   = csr_rd_ack | csr_wr_ack;
  assign reg_rsp.rdata = csr_rd_data;
  assign reg_rsp.error = csr_rd_err | csr_wr_err;
  assign reg_rsp.stall = reg_req.write ? csr_stall_wr : csr_stall_rd;

  // CSR <-> Core hardware interface
  ahb5_pio_regs__in_t  hwif_in;
  ahb5_pio_regs__out_t hwif_out;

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
  // PeakRDL-Generated RP2350 PIO CSR Block
  // ---------------------------------------------------------------------------
  ahb5_pio_csr u_csr (
      .clk                 (clk_i),
      .arst_n              (rst_ni),
      .s_cpuif_req         (reg_req.valid),
      .s_cpuif_req_is_wr   (reg_req.write),
      .s_cpuif_addr        (reg_req.addr),
      .s_cpuif_wr_data     (reg_req.wdata),
      .s_cpuif_wr_biten    (reg_req.wbiten),
      .s_cpuif_req_stall_wr(csr_stall_wr),
      .s_cpuif_req_stall_rd(csr_stall_rd),
      .s_cpuif_rd_ack      (csr_rd_ack),
      .s_cpuif_rd_err      (csr_rd_err),
      .s_cpuif_rd_data     (csr_rd_data),
      .s_cpuif_wr_ack      (csr_wr_ack),
      .s_cpuif_wr_err      (csr_wr_err),
      .hwif_in             (hwif_in),
      .hwif_out            (hwif_out)
  );

  // ---------------------------------------------------------------------------
  // Protocol-Agnostic RP2350 PIO Core
  // ---------------------------------------------------------------------------
  ahb5_pio_core u_core (
      .clk_i     (clk_i),
      .rst_ni    (rst_ni),
      .hwif_out_i(hwif_out),
      .hwif_in_o (hwif_in),
      .gpio_in_i (gpio_in_i),
      .gpio_out_o(gpio_out_o),
      .gpio_oe_o (gpio_oe_o),
      .irq_o     (irq_o)
  );

endmodule : ahb5_pio_top
