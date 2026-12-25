// SPDX-License-Identifier: MIT
// Copyright (c) Mohamed AARAB
//
/// @file ahb5_pio_core.sv
/// @brief Protocol-agnostic core logic skeleton for ahb5_pio.
/// @details Completely decoupled from the AHB5 bus wrapper so future
///          bus protocols (APB, AXI4-Lite, Wishbone) can reuse this core untouched.

module ahb5_pio_core
  import ahb5_pio_pkg::*;
#(
    parameter int unsigned DATA_W = ahb5_pio_pkg::CFG_DATA_W
) (
    /// System clock.
    input  logic              clk_i,
    /// Active-low reset (async_low).
    input  logic              rst_ni,

    // Control inputs from CSR block
    /// Core enable control bit.
    input  logic              ctrl_enable_i,
    /// Software reset pulse (1 cycle, synchronous to clk_i).
    input  logic              ctrl_sw_rst_i,
    /// Scratch/configuration value from CSR.
    input  logic [DATA_W-1:0] scratch_i,
    /// Interrupt enable bit.
    input  logic              irq_en_i,
    /// Interrupt status clear pulse (write-1-to-clear from CSR).
    input  logic              irq_clr_i,

    // Status outputs to CSR block
    /// Core busy indicator.
    output logic              status_busy_o,
    /// Latched interrupt status.
    output logic              irq_stat_o,
    /// Sample activity counter (visible via status / debug).
    output logic [15:0]       tick_count_o,

    // Top-level interrupt output
    /// Active-high masked interrupt request.
    output logic              irq_o
);

  logic [15:0] tick_q;
  logic        irq_stat_q;

  logic _unused_ok;
  assign _unused_ok = &{1'b0, scratch_i};

  always_ff @(posedge clk_i or negedge rst_ni) begin : p_core_seq
    if (!rst_ni) begin
      tick_q     <= 16'd0;
      irq_stat_q <= 1'b0;
    end else if (ctrl_sw_rst_i) begin
      tick_q     <= 16'd0;
      irq_stat_q <= 1'b0;
    end else begin
      if (ctrl_enable_i) begin
        tick_q <= tick_q + 16'd1;
        if (&tick_q) begin
          irq_stat_q <= 1'b1;
        end
      end
      if (irq_clr_i) begin
        irq_stat_q <= 1'b0;
      end
    end
  end

  assign status_busy_o = ctrl_enable_i;
  assign tick_count_o  = tick_q;
  assign irq_stat_o    = irq_stat_q;
  assign irq_o         = irq_stat_q & irq_en_i;

endmodule : ahb5_pio_core
