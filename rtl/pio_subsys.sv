// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Copyright (c) 2026 Mohamed AARAB
//
/// @file pio_subsys.sv
/// @brief Bus-agnostic RP2350-compatible PIO subsystem.
/// @details Bundles the three bus-independent layers of the PIO peripheral:
///          1. `pio_atomic_if` — RP2xxx atomic register alias engine
///             (+0x1000 XOR, +0x2000 SET, +0x3000 CLR).
///          2. `pio_csr`       — PeakRDL-generated RP2350 PIO register bank.
///          3. `pio_core`      — 4-SM PIO execution engine, FIFOs, IMEM, GPIOs.
///
///          Every bus-specific wrapper (`pio_ahb5_top`, `pio_axil_top`,
///          `pio_apb_top`, …) simply pairs its bus adapter with `pio_subsys`.

module pio_subsys
  import pio_pkg::*;
  import pio_csr_pkg::*;
#(
    /// Enable RP2xxx atomic register aliases (+0x1000/+0x2000/+0x3000).
    parameter bit ENABLE_ALIASES = 1'b1
) (
    /// System clock (rising edge active).
    input  logic                 clk_i,
    /// Active-low asynchronous reset.
    input  logic                 rst_ni,

    /// Protocol-agnostic peripheral bus (from any `pio_<bus>_if` adapter).
    input  pio_bus_req_t         bus_req_i,
    output pio_bus_rsp_t         bus_rsp_o,

    /// 32-pin PIO GPIO interface (connect to IOBUF tristates in FPGA top).
    input  logic [NUM_GPIO-1:0]  gpio_in_i,
    output logic [NUM_GPIO-1:0]  gpio_out_o,
    output logic [NUM_GPIO-1:0]  gpio_oe_o,

    /// System interrupt outputs (PIO IRQ0 and IRQ1).
    output logic [1:0]           irq_o
);

  // Internal CSR passthrough bus (between pio_atomic_if and pio_csr)
  reg_req_t csr_req;
  reg_rsp_t csr_rsp;

  // PeakRDL passthrough response signals
  logic        csr_stall_wr;
  logic        csr_stall_rd;
  logic        csr_rd_ack;
  logic        csr_rd_err;
  logic [31:0] csr_rd_data;
  logic        csr_wr_ack;
  logic        csr_wr_err;

  assign csr_rsp.ack   = csr_rd_ack | csr_wr_ack;
  assign csr_rsp.rdata = csr_rd_data;
  assign csr_rsp.error = csr_rd_err | csr_wr_err;
  assign csr_rsp.stall = csr_req.write ? csr_stall_wr : csr_stall_rd;

  // CSR <-> Core hardware interface
  pio_regs__in_t  hwif_in;
  pio_regs__out_t hwif_out;

  // ---------------------------------------------------------------------------
  // RP2xxx Atomic Register Alias Engine
  // ---------------------------------------------------------------------------
  pio_atomic_if #(
      .ENABLE_ALIASES(ENABLE_ALIASES)
  ) u_atomic_if (
      .clk_i    (clk_i),
      .rst_ni   (rst_ni),
      .bus_req_i(bus_req_i),
      .bus_rsp_o(bus_rsp_o),
      .csr_req_o(csr_req),
      .csr_rsp_i(csr_rsp)
  );

  // ---------------------------------------------------------------------------
  // PeakRDL-Generated RP2350 PIO CSR Block
  // ---------------------------------------------------------------------------
  pio_csr u_csr (
      .clk                 (clk_i),
      .arst_n              (rst_ni),
      .s_cpuif_req         (csr_req.valid),
      .s_cpuif_req_is_wr   (csr_req.write),
      .s_cpuif_addr        (csr_req.addr),
      .s_cpuif_wr_data     (csr_req.wdata),
      .s_cpuif_wr_biten    (csr_req.wbiten),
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
  pio_core u_core (
      .clk_i     (clk_i),
      .rst_ni    (rst_ni),
      .hwif_out_i(hwif_out),
      .hwif_in_o (hwif_in),
      .gpio_in_i (gpio_in_i),
      .gpio_out_o(gpio_out_o),
      .gpio_oe_o (gpio_oe_o),
      .irq_o     (irq_o)
  );

endmodule : pio_subsys
