// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Copyright (c) Mohamed AARAB
//
/// @file pio_clkdiv.sv
/// @brief Fractional 16.8 clock divider producing a single-cycle clock enable.
/// @details Implements the RP2040/RP2350 PIO fractional clock divider:
///            f_sm = f_sys / (div_int + div_frac / 256)
///          where `div_int == 0` encodes 65536 (fractional part masked to 0 so
///          illegal `div_int == 0, div_frac != 0` cannot wrap 16'hFFFF + 1).
///
///          Design note (FPGA + ASIC): this module NEVER generates a gated or
///          derived clock. It emits a synchronous `clk_en_o` pulse on `clk_i`,
///          avoiding clock-tree skew on Xilinx 7-series and keeping STA simple.
///
///          The divider is free-running regardless of `SM_ENABLE`, so multiple
///          state machines restarted simultaneously via `CTRL.CLKDIV_RESTART`
///          stay in exact phase lockstep.

module pio_clkdiv (
    input  logic        clk_i,
    input  logic        rst_ni,
    /// Synchronous phase reset from CTRL.CLKDIV_RESTART (registered 1-cycle pulse).
    input  logic        restart_i,
    /// Integer part of the divisor (0 means 65536).
    input  logic [15:0] div_int_i,
    /// Fractional part of the divisor (in 1/256ths of a cycle).
    input  logic [7:0]  div_frac_i,
    /// Single-cycle clock enable for the state machine.
    output logic        clk_en_o
);

  logic [15:0] int_cnt_q;
  logic [7:0]  frac_acc_q;

  // First-order delta-sigma fractional accumulation.
  logic        cnt_zero;
  logic [7:0]  div_frac_eff;
  logic [8:0]  frac_sum;
  logic        frac_carry;
  logic [15:0] reload_val;

  assign cnt_zero     = (int_cnt_q == 16'd0);
  // Mask div_frac_i when div_int_i == 0 (65536) to prevent 16'hFFFF + 1 wrap.
  assign div_frac_eff = (div_int_i == 16'd0) ? 8'd0 : div_frac_i;
  assign frac_sum     = {1'b0, frac_acc_q} + {1'b0, div_frac_eff};
  assign frac_carry   = frac_sum[8];

  // Note: 16-bit unsigned (div_int_i - 16'd1) maps 0 -> 16'hFFFF (65535),
  // which gives a 65536-cycle period when combined with the clk_en_o cycle.
  // When div_int_i == 1 and div_frac_i == 0, reload_val == 0 -> clk_en_o = 1 every cycle.
  assign reload_val = (div_int_i - 16'd1) + {15'd0, frac_carry};
  assign clk_en_o   = cnt_zero && !restart_i;

  always_ff @(posedge clk_i or negedge rst_ni) begin : p_clkdiv_seq
    if (!rst_ni) begin
      int_cnt_q  <= 16'd0;
      frac_acc_q <= 8'd0;
    end else if (restart_i) begin
      int_cnt_q  <= 16'd0;
      frac_acc_q <= 8'd0;
    end else if (cnt_zero) begin
      int_cnt_q  <= reload_val;
      frac_acc_q <= frac_sum[7:0];
    end else begin
      int_cnt_q  <= int_cnt_q - 16'd1;
    end
  end

endmodule : pio_clkdiv
