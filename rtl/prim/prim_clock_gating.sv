// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Copyright (c) Mohamed AARAB
//
/// @file prim_clock_gating.sv
/// @brief Dual-target FPGA / ASIC integrated clock gating (ICG) wrapper.
/// @details - `TARGET_FPGA`: instantiates Xilinx 7-series `BUFGCE` (glitch-free
///            global clock buffer enable; never uses fabric latch+AND gating).
///          - `TARGET_ASIC`: replace behavioral model with foundry ICG cell
///            (e.g. `sky130_fd_sc_hd__dlclkp_1`) during physical implementation.
///          - Simulation / generic default: glitch-free negative-edge latch + AND.

module prim_clock_gating (
    input  logic clk_i,
    input  logic en_i,
    input  logic test_en_i,
    output logic clk_o
);

`ifdef TARGET_FPGA
  logic _unused_test_en;
  assign _unused_test_en = test_en_i;

  BUFGCE u_bufgce (
      .I (clk_i),
      .CE(en_i),
      .O (clk_o)
  );
`else
  // ASIC placeholder (swap for foundry ICG e.g. sky130_fd_sc_hd__dlclkp_1) & sim model.
  logic en_latched;

  // verilator lint_off LATCH
  always_latch begin : p_icg_latch
    if (!clk_i) begin
      en_latched = en_i | test_en_i;
    end
  end
  // verilator lint_on LATCH

  assign clk_o = clk_i & en_latched;
`endif

endmodule : prim_clock_gating
