// SPDX-License-Identifier: MIT
// Copyright (c) Mohamed AARAB
//
/// @file prim_clock_gating.sv
/// @brief Dual-target FPGA / ASIC integrated clock gating (ICG) wrapper.
/// @details Define `TARGET_ASIC` to instantiate a foundry-specific ICG cell.
///          Otherwise uses a clean behavioral/FPGA-friendly clock gating model.

module prim_clock_gating (
    input  logic clk_i,
    input  logic en_i,
    input  logic test_en_i,
    output logic clk_o
);

`ifdef TARGET_ASIC
  // Replace with foundry standard-cell ICG (e.g., sky130_fd_sc_hd__dlclkp_1)
  logic en_latched;

  // verilator lint_off LATCH
  always_latch begin
    if (!clk_i) begin
      en_latched = en_i | test_en_i;
    end
  end
  // verilator lint_on LATCH

  assign clk_o = clk_i & en_latched;
`else
  // FPGA / behavioral fallback: prefer BUFGCE on Xilinx or clock enables in RTL
  logic en_latched;

  // verilator lint_off LATCH
  always_latch begin
    if (!clk_i) begin
      en_latched = en_i | test_en_i;
    end
  end
  // verilator lint_on LATCH

  assign clk_o = clk_i & en_latched;
`endif

endmodule : prim_clock_gating
