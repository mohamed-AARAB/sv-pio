// SPDX-License-Identifier: MIT
// Copyright (c) Mohamed AARAB
//
/// @file pio_fifo.sv
/// @brief Per-SM dual 4-deep (joinable to 8-deep) TX/RX FIFO with RP2350 PUT/GET.
/// @details Uses a single 8 x 32-bit storage array shared between TX and RX:
///          - Normal mode     : TX = slots 0..3 (depth 4), RX = slots 4..7 (depth 4)
///          - FJOIN_TX        : TX = slots 0..7 (depth 8), RX disabled
///          - FJOIN_RX        : RX = slots 0..7 (depth 8), TX disabled
///          - FJOIN_RX_PUT/GET: TX = slots 0..3 (depth 4), RX disabled as FIFO,
///                              slots 4..7 exposed as 4 random-access registers
///                              for RP2350 `MOV rxfifo[idx], ISR` / `MOV OSR, rxfifo[idx]`
///                              and CPU `RXFx_PUTGETy`.
///
///          Changing any FJOIN bit automatically flushes both FIFOs (RP2350 spec).

module pio_fifo (
    input  logic        clk_i,
    input  logic        rst_ni,

    // Join / mode configuration (from SMx_SHIFTCTRL)
    input  logic        fjoin_tx_i,
    input  logic        fjoin_rx_i,
    input  logic        fjoin_rx_put_i,
    input  logic        fjoin_rx_get_i,

    // CPU TX FIFO write port (TXFx)
    input  logic        cpu_tx_push_i,
    input  logic [31:0] cpu_tx_wdata_i,

    // CPU RX FIFO read port (RXFx)
    input  logic        cpu_rx_pop_i,
    output logic [31:0] cpu_rx_rdata_o,

    // SM TX FIFO read port (PULL / autopull)
    input  logic        sm_tx_pop_i,
    output logic [31:0] sm_tx_rdata_o,

    // SM RX FIFO write port (PUSH / autopush)
    input  logic        sm_rx_push_i,
    input  logic [31:0] sm_rx_wdata_i,

    // RP2350 random access to RX FIFO storage (slots 4..7)
    input  logic        sm_rxf_put_en_i,
    input  logic [1:0]  sm_rxf_put_idx_i,
    input  logic [31:0] sm_rxf_put_data_i,
    input  logic [1:0]  sm_rxf_get_idx_i,
    output logic [31:0] sm_rxf_get_data_o,

    input  logic        cpu_pg_we_i,
    input  logic [1:0]  cpu_pg_idx_i,
    input  logic [31:0] cpu_pg_wdata_i,
    input  logic [31:0] cpu_pg_wbiten_i,
    output logic [31:0] cpu_pg_rdata_o,

    // Status & debug flags
    output logic        tx_full_o,
    output logic        tx_empty_o,
    output logic [3:0]  tx_level_o,
    output logic        rx_full_o,
    output logic        rx_empty_o,
    output logic [3:0]  rx_level_o,
    output logic        tx_over_o,
    output logic        rx_under_o
);

  // 8 x 32-bit shared storage array.
  // Deliberately un-reset (saves 256 reset routes per SM); reads of empty FIFOs
  // return 0 via the status muxes below, and PUTGET slots are written before use.
  logic [31:0] mem_q [8];

  // FIFO pointers and occupancy counts (0..8).
  logic [2:0] tx_wptr_q, tx_rptr_q;
  logic [3:0] tx_cnt_q;
  logic [2:0] rx_wptr_q, rx_rptr_q;
  logic [3:0] rx_cnt_q;

  // Detect any change in FJOIN configuration to trigger an automatic flush.
  logic [3:0] fjoin_cfg, fjoin_cfg_q;
  logic       flush_fifos;

  assign fjoin_cfg   = {fjoin_rx_i, fjoin_tx_i, fjoin_rx_put_i, fjoin_rx_get_i};
  assign flush_fifos = (fjoin_cfg != fjoin_cfg_q);

  // Effective modes (FJOIN_RX_PUT/GET take precedence over FJOIN_TX/RX).
  logic rx_putget_mode;
  logic tx_joined;
  logic rx_joined;
  logic tx_disabled;
  logic rx_disabled;
  logic [3:0] tx_depth;
  logic [3:0] rx_depth;

  assign rx_putget_mode = fjoin_rx_put_i | fjoin_rx_get_i;
  assign tx_joined      = !rx_putget_mode && fjoin_tx_i && !fjoin_rx_i;
  assign rx_joined      = !rx_putget_mode && fjoin_rx_i && !fjoin_tx_i;
  assign tx_disabled    = rx_joined;
  assign rx_disabled    = tx_joined | rx_putget_mode;

  assign tx_depth = tx_disabled ? 4'd0 : (tx_joined ? 4'd8 : 4'd4);
  assign rx_depth = rx_disabled ? 4'd0 : (rx_joined ? 4'd8 : 4'd4);

  // Status outputs (disabled FIFO reports both full and empty, level = 0).
  assign tx_empty_o = tx_disabled || (tx_cnt_q == 4'd0);
  assign tx_full_o  = tx_disabled || (tx_cnt_q >= tx_depth);
  assign tx_level_o = tx_disabled ? 4'd0 : tx_cnt_q;

  assign rx_empty_o = rx_disabled || (rx_cnt_q == 4'd0);
  assign rx_full_o  = rx_disabled || (rx_cnt_q >= rx_depth);
  assign rx_level_o = rx_disabled ? 4'd0 : rx_cnt_q;

  // Physical slot index calculation:
  //   TX always starts at slot 0 (wraps at 4 in normal mode, 8 in FJOIN_TX).
  //   RX starts at slot 4 in normal mode (4 + ptr[1:0]), slot 0 in FJOIN_RX.
  logic [2:0] tx_wslot, tx_rslot;
  logic [2:0] rx_wslot, rx_rslot;

  assign tx_wslot = tx_joined ? tx_wptr_q : {1'b0, tx_wptr_q[1:0]};
  assign tx_rslot = tx_joined ? tx_rptr_q : {1'b0, tx_rptr_q[1:0]};
  assign rx_wslot = rx_joined ? rx_wptr_q : {1'b1, rx_wptr_q[1:0]};
  assign rx_rslot = rx_joined ? rx_rptr_q : {1'b1, rx_rptr_q[1:0]};

  // Combinational read outputs.
  assign sm_tx_rdata_o  = tx_empty_o ? 32'd0 : mem_q[tx_rslot];
  assign cpu_rx_rdata_o = rx_empty_o ? 32'd0 : mem_q[rx_rslot];

  // RP2350 PUT/GET random access to slots 4..7.
  logic cpu_pg_can_rd, cpu_pg_can_wr;
  assign cpu_pg_can_rd     = fjoin_rx_put_i && !fjoin_rx_get_i;
  assign cpu_pg_can_wr     = fjoin_rx_get_i && !fjoin_rx_put_i;
  assign sm_rxf_get_data_o = fjoin_rx_get_i ? mem_q[{1'b1, sm_rxf_get_idx_i}] : 32'd0;
  assign cpu_pg_rdata_o    = cpu_pg_can_rd  ? mem_q[{1'b1, cpu_pg_idx_i}]     : 32'd0;

  // Accepted push/pop qualifiers and debug flags.
  logic tx_push_ok, tx_pop_ok;
  logic rx_push_ok, rx_pop_ok;

  assign tx_push_ok = cpu_tx_push_i && !tx_full_o;
  assign tx_pop_ok  = sm_tx_pop_i   && !tx_empty_o;
  assign rx_push_ok = sm_rx_push_i  && !rx_full_o;
  assign rx_pop_ok  = cpu_rx_pop_i  && !rx_empty_o;

  assign tx_over_o  = cpu_tx_push_i && tx_full_o;
  assign rx_under_o = cpu_rx_pop_i  && rx_empty_o;

  // Next pointer wrap helper (mod 4 or mod 8).
  function automatic logic [2:0] ptr_inc(input logic [2:0] p, input logic joined);
    return joined ? (p + 3'd1) : {1'b0, p[1:0] + 2'd1};
  endfunction

  // Pointer & count registers.
  always_ff @(posedge clk_i or negedge rst_ni) begin : p_fifo_ctrl_seq
    if (!rst_ni) begin
      fjoin_cfg_q <= 4'd0;
      tx_wptr_q   <= 3'd0;
      tx_rptr_q   <= 3'd0;
      tx_cnt_q    <= 4'd0;
      rx_wptr_q   <= 3'd0;
      rx_rptr_q   <= 3'd0;
      rx_cnt_q    <= 4'd0;
    end else begin
      fjoin_cfg_q <= fjoin_cfg;
      if (flush_fifos) begin
        tx_wptr_q <= 3'd0;
        tx_rptr_q <= 3'd0;
        tx_cnt_q  <= 4'd0;
        rx_wptr_q <= 3'd0;
        rx_rptr_q <= 3'd0;
        rx_cnt_q  <= 4'd0;
      end else begin
        // TX FIFO update
        if (tx_push_ok) begin
          tx_wptr_q <= ptr_inc(tx_wptr_q, tx_joined);
        end
        if (tx_pop_ok) begin
          tx_rptr_q <= ptr_inc(tx_rptr_q, tx_joined);
        end
        unique case ({tx_push_ok, tx_pop_ok})
          2'b10:   tx_cnt_q <= tx_cnt_q + 4'd1;
          2'b01:   tx_cnt_q <= tx_cnt_q - 4'd1;
          default: tx_cnt_q <= tx_cnt_q;
        endcase

        // RX FIFO update
        if (rx_push_ok) begin
          rx_wptr_q <= ptr_inc(rx_wptr_q, rx_joined);
        end
        if (rx_pop_ok) begin
          rx_rptr_q <= ptr_inc(rx_rptr_q, rx_joined);
        end
        unique case ({rx_push_ok, rx_pop_ok})
          2'b10:   rx_cnt_q <= rx_cnt_q + 4'd1;
          2'b01:   rx_cnt_q <= rx_cnt_q - 4'd1;
          default: rx_cnt_q <= rx_cnt_q;
        endcase
      end
    end
  end

  // Shared storage writes (no async reset on data flops).
  always_ff @(posedge clk_i) begin : p_fifo_mem_seq
    if (!flush_fifos) begin
      if (tx_push_ok) begin
        mem_q[tx_wslot] <= cpu_tx_wdata_i;
      end
      if (rx_push_ok) begin
        mem_q[rx_wslot] <= sm_rx_wdata_i;
      end
      if (fjoin_rx_put_i && sm_rxf_put_en_i) begin
        mem_q[{1'b1, sm_rxf_put_idx_i}] <= sm_rxf_put_data_i;
      end
      if (cpu_pg_can_wr && cpu_pg_we_i) begin
        mem_q[{1'b1, cpu_pg_idx_i}] <=
            (mem_q[{1'b1, cpu_pg_idx_i}] & ~cpu_pg_wbiten_i) |
            (cpu_pg_wdata_i & cpu_pg_wbiten_i);
      end
    end
  end

endmodule : pio_fifo
