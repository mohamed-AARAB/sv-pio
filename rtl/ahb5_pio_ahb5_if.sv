// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Copyright (c) Mohamed AARAB
//
/// @file ahb5_pio_ahb5_if.sv
/// @brief AMBA 5 AHB subordinate interface adapter for ahb5_pio.
/// @details Translates pipelined AHB5 address/data phases onto the internal
///          `reg_req_t` / `reg_rsp_t` pulse-and-ack register bus.
///
///          Key features:
///          - Single-cycle `valid` pulse per bus transfer, so wait states never
///            re-trigger destructive reads (RXF pop) or write pulses (TXF push).
///          - RP2xxx atomic register aliases via `haddr_i[13:12]`:
///              * `2'b00` NORMAL : plain write
///              * `2'b01` XOR    : 2-cycle read-modify-write (`reg ^= hwdata`)
///              * `2'b10` SET    : 1-cycle bit-masked write (`reg |= hwdata`)
///              * `2'b11` CLR    : 1-cycle bit-masked write (`reg &= ~hwdata`)
///          - Configurable byte write strobes (`HSIZE` = byte, halfword, word).
///          - Compliant 2-cycle AHB5 ERROR response on alignment/size/decode errors.

module ahb5_pio_ahb5_if
  import ahb5_pio_pkg::*;
#(
    parameter int unsigned ADDR_W = 14,  ///< [13:12] atomic alias, [11:0] CSR offset.
    parameter int unsigned DATA_W = ahb5_pio_pkg::CFG_DATA_W,
    parameter int unsigned STRB_W = DATA_W / 8
) (
    /// System clock (rising edge active).
    input  logic              clk_i,
    /// Active-low asynchronous reset.
    input  logic              rst_ni,

    // AMBA 5 AHB Subordinate Interface
    input  logic              hsel_i,
    input  logic [1:0]        htrans_i,
    input  logic              hready_i,
    input  logic              hwrite_i,
    input  logic [2:0]        hsize_i,
    input  logic [2:0]        hburst_i,
    input  logic [3:0]        hprot_i,
    input  logic [ADDR_W-1:0] haddr_i,
    input  logic [DATA_W-1:0] hwdata_i,
    output logic [DATA_W-1:0] hrdata_o,
    output logic              hreadyout_o,
    output logic              hresp_o,

    // Internal Protocol-Agnostic Register Bus (PeakRDL passthrough compatible)
    output reg_req_t          reg_req_o,
    input  reg_rsp_t          reg_rsp_i
);

  // Elaboration-time parameter guards (byte strobes assume 32b; aliases need CSR_ADDR_W+2).
  if (DATA_W != 32) begin : gen_bad_data_w
    $error("ahb5_pio_ahb5_if: DATA_W (%0d) must be 32", DATA_W);
  end
  if (ADDR_W < (CSR_ADDR_W + 2)) begin : gen_bad_addr_w
    $error("ahb5_pio_ahb5_if: ADDR_W (%0d) must be >= %0d", ADDR_W, CSR_ADDR_W + 2);
  end

  // ---------------------------------------------------------------------------
  // Local constants & types
  // ---------------------------------------------------------------------------
  localparam logic [1:0] HTRANS_IDLE   = 2'b00;
  localparam logic [1:0] HTRANS_BUSY   = 2'b01;
  localparam logic [1:0] HTRANS_NONSEQ = 2'b10;
  localparam logic [1:0] HTRANS_SEQ    = 2'b11;

  localparam int unsigned BYTE_OFF_W = $clog2(STRB_W);

  typedef enum logic [2:0] {
    ST_IDLE   = 3'd0,
    ST_DATA   = 3'd1,
    ST_XOR_RD = 3'd2,
    ST_XOR_WR = 3'd3,
    ST_ERR_C1 = 3'd4,
    ST_ERR_C2 = 3'd5
  } ahb_state_e;

  // ---------------------------------------------------------------------------
  // Internal signals
  // ---------------------------------------------------------------------------
  ahb_state_e            state_q, state_d;
  logic                  addr_valid;
  logic                  size_or_align_err;
  logic                  addr_write_q;
  logic [CSR_ADDR_W-1:2] addr_word_q;
  alias_e                alias_q;
  logic [STRB_W-1:0]     wstrb_q;
  logic [STRB_W-1:0]     wstrb_calc;
  logic                  req_sent_q, req_sent_d;
  logic [DATA_W-1:0]     xor_rdata_q, xor_rdata_d;
  logic [DATA_W-1:0]     byte_biten;
  alias_e                next_alias;

  // Tie off informational AHB5 signals cleanly for strict lint (-Wall).
  logic _unused_ok;
  assign _unused_ok = &{1'b0, hburst_i, hprot_i, HTRANS_IDLE, HTRANS_BUSY};

  // Valid incoming AHB5 address phase targeted at this subordinate.
  assign addr_valid = hsel_i && hready_i &&
                      ((htrans_i == HTRANS_NONSEQ) || (htrans_i == HTRANS_SEQ));

  assign next_alias = alias_e'(haddr_i[CSR_ADDR_W+1:CSR_ADDR_W]);

  // Expand 4-bit byte strobe into a 32-bit per-bit write enable mask.
  always_comb begin : p_byte_biten
    for (int unsigned b = 0; b < STRB_W; b++) begin
      byte_biten[b*8+:8] = {8{wstrb_q[b]}};
    end
  end

  // ---------------------------------------------------------------------------
  // HSIZE / HADDR alignment check and byte write strobe calculation
  // ---------------------------------------------------------------------------
  always_comb begin : p_strobe_and_align
    size_or_align_err = 1'b0;
    wstrb_calc        = '0;

    unique case (hsize_i)
      3'd0: begin
        size_or_align_err = 1'b0;
        wstrb_calc        = {{(STRB_W - 1) {1'b0}}, 1'b1} << haddr_i[BYTE_OFF_W-1:0];
      end
      3'd1: begin
        size_or_align_err = haddr_i[0];
        if (!haddr_i[0]) begin
          wstrb_calc = {{(STRB_W - 2) {1'b0}}, 2'b11} << {haddr_i[BYTE_OFF_W-1:1], 1'b0};
        end
      end
      3'd2: begin
        size_or_align_err = |haddr_i[1:0];
        if (!(|haddr_i[1:0])) begin
          wstrb_calc = '1;
        end
      end
      default: begin
        size_or_align_err = 1'b1;
        wstrb_calc        = '0;
      end
    endcase
  end

  // Helper: pick the next state for a newly accepted address phase.
  function automatic ahb_state_e next_state_for_addr(
      input logic   err,
      input logic   wr,
      input alias_e al
  );
    if (err) begin
      return ST_ERR_C1;
    end else if (wr && (al == ALIAS_XOR)) begin
      return ST_XOR_RD;
    end else begin
      return ST_DATA;
    end
  endfunction

  // ---------------------------------------------------------------------------
  // Register bus request output (depends only on registered state + hwdata_i,
  // never on reg_rsp_i — keeps the AHB5 <-> CSR path free of false loops)
  // ---------------------------------------------------------------------------
  always_comb begin : p_reg_req_comb
    reg_req_o        = '0;
    reg_req_o.addr   = {addr_word_q, 2'b00};
    reg_req_o.write  = addr_write_q;
    reg_req_o.wdata  = hwdata_i;
    reg_req_o.wbiten = addr_write_q ? byte_biten : '0;

    unique case (state_q)
      ST_DATA: begin
        reg_req_o.valid = !req_sent_q;
        if (addr_write_q) begin
          unique case (alias_q)
            ALIAS_SET: begin
              reg_req_o.wdata  = '1;
              reg_req_o.wbiten = hwdata_i & byte_biten;
            end
            ALIAS_CLR: begin
              reg_req_o.wdata  = '0;
              reg_req_o.wbiten = hwdata_i & byte_biten;
            end
            default: begin
              reg_req_o.wdata  = hwdata_i;
              reg_req_o.wbiten = byte_biten;
            end
          endcase
        end
      end

      ST_XOR_RD: begin
        reg_req_o.valid  = !req_sent_q;
        reg_req_o.write  = 1'b0;
        reg_req_o.wbiten = '0;
      end

      ST_XOR_WR: begin
        reg_req_o.valid  = !req_sent_q;
        reg_req_o.write  = 1'b1;
        reg_req_o.wdata  = xor_rdata_q ^ hwdata_i;
        reg_req_o.wbiten = byte_biten;
      end

      default: begin
        reg_req_o.valid = 1'b0;
      end
    endcase
  end

  // ---------------------------------------------------------------------------
  // Next-state & AHB5 response logic
  //   Protocol invariant: a responder never asserts `ack` on a stalled cycle
  //   (`!(reg_rsp_i.ack && reg_rsp_i.stall)` when `reg_req_o.valid` is high).
  // ---------------------------------------------------------------------------
  always_comb begin : p_fsm_comb
    state_d     = state_q;
    req_sent_d  = req_sent_q;
    xor_rdata_d = xor_rdata_q;
    hreadyout_o = 1'b1;
    hresp_o     = 1'b0;
    hrdata_o    = '0;

    unique case (state_q)
      ST_IDLE: begin
        hreadyout_o = 1'b1;
        hresp_o     = 1'b0;
        req_sent_d  = 1'b0;
        if (addr_valid) begin
          state_d = next_state_for_addr(size_or_align_err, hwrite_i, next_alias);
        end
      end

      ST_DATA: begin
        hrdata_o = reg_rsp_i.rdata;

        if (!reg_rsp_i.ack) begin
          hreadyout_o = 1'b0;
          hresp_o     = 1'b0;
          state_d     = ST_DATA;
          if (!req_sent_q && !reg_rsp_i.stall) begin
            req_sent_d = 1'b1;
          end
        end else if (reg_rsp_i.error) begin
          // Cycle 1 of 2-cycle AHB5 ERROR response: HRESP=1, HREADYOUT=0.
          hreadyout_o = 1'b0;
          hresp_o     = 1'b1;
          req_sent_d  = 1'b0;
          state_d     = ST_ERR_C2;
        end else begin
          hreadyout_o = 1'b1;
          hresp_o     = 1'b0;
          req_sent_d  = 1'b0;
          if (addr_valid) begin
            state_d = next_state_for_addr(size_or_align_err, hwrite_i, next_alias);
          end else begin
            state_d = ST_IDLE;
          end
        end
      end

      ST_XOR_RD: begin
        // Phase 1 of atomic XOR: read the current register value while stalling AHB.
        hreadyout_o = 1'b0;
        hresp_o     = 1'b0;

        if (!reg_rsp_i.ack) begin
          state_d = ST_XOR_RD;
          if (!req_sent_q && !reg_rsp_i.stall) begin
            req_sent_d = 1'b1;
          end
        end else if (reg_rsp_i.error) begin
          hresp_o    = 1'b1;
          req_sent_d = 1'b0;
          state_d    = ST_ERR_C2;
        end else begin
          xor_rdata_d = reg_rsp_i.rdata;
          req_sent_d  = 1'b0;
          state_d     = ST_XOR_WR;
        end
      end

      ST_XOR_WR: begin
        // Phase 2 of atomic XOR: write back (old ^ hwdata) under byte mask.
        if (!reg_rsp_i.ack) begin
          hreadyout_o = 1'b0;
          hresp_o     = 1'b0;
          state_d     = ST_XOR_WR;
          if (!req_sent_q && !reg_rsp_i.stall) begin
            req_sent_d = 1'b1;
          end
        end else if (reg_rsp_i.error) begin
          hreadyout_o = 1'b0;
          hresp_o     = 1'b1;
          req_sent_d  = 1'b0;
          state_d     = ST_ERR_C2;
        end else begin
          hreadyout_o = 1'b1;
          hresp_o     = 1'b0;
          req_sent_d  = 1'b0;
          if (addr_valid) begin
            state_d = next_state_for_addr(size_or_align_err, hwrite_i, next_alias);
          end else begin
            state_d = ST_IDLE;
          end
        end
      end

      ST_ERR_C1: begin
        // Cycle 1 of address-phase detected error: HRESP=1, HREADYOUT=0.
        hreadyout_o = 1'b0;
        hresp_o     = 1'b1;
        req_sent_d  = 1'b0;
        state_d     = ST_ERR_C2;
      end

      ST_ERR_C2: begin
        // Cycle 2 of 2-cycle AHB5 ERROR response: HRESP=1, HREADYOUT=1.
        hreadyout_o = 1'b1;
        hresp_o     = 1'b1;
        req_sent_d  = 1'b0;
        if (addr_valid) begin
          state_d = next_state_for_addr(size_or_align_err, hwrite_i, next_alias);
        end else begin
          state_d = ST_IDLE;
        end
      end

      default: begin
        state_d    = ST_IDLE;
        req_sent_d = 1'b0;
      end
    endcase
  end

  // ---------------------------------------------------------------------------
  // State & address-phase pipeline registers
  // ---------------------------------------------------------------------------
  always_ff @(posedge clk_i or negedge rst_ni) begin : p_fsm_seq
    if (!rst_ni) begin
      state_q      <= ST_IDLE;
      addr_write_q <= 1'b0;
      addr_word_q  <= '0;
      alias_q      <= ALIAS_NORMAL;
      wstrb_q      <= '0;
      req_sent_q   <= 1'b0;
      xor_rdata_q  <= '0;
    end else begin
      state_q     <= state_d;
      req_sent_q  <= req_sent_d;
      xor_rdata_q <= xor_rdata_d;
      if (addr_valid && hreadyout_o) begin
        addr_write_q <= hwrite_i;
        addr_word_q  <= haddr_i[CSR_ADDR_W-1:2];
        alias_q      <= next_alias;
        wstrb_q      <= wstrb_calc;
      end
    end
  end

  // ---------------------------------------------------------------------------
  // Protocol Assertions (Simulation & Formal)
  // ---------------------------------------------------------------------------
`ifdef FORMAL
  logic f_past_valid;
  initial f_past_valid = 1'b0;
  always_ff @(posedge clk_i) f_past_valid <= 1'b1;

  // Reset invariants: AHB5 subordinate must exit reset with HREADYOUT=1 and HRESP=0.
  always_ff @(posedge clk_i) begin
    if (f_past_valid && !$past(rst_ni)) begin
      assert (hreadyout_o == 1'b1);
      assert (hresp_o == 1'b0);
    end
  end

  // AHB5 2-cycle ERROR response protocol check:
  // If HRESP=1 and HREADYOUT=0 in cycle N, then in cycle N+1 HRESP=1 and HREADYOUT=1.
  always_ff @(posedge clk_i) begin
    if (f_past_valid && rst_ni && $past(rst_ni)) begin
      if ($past(hresp_o) && !$past(hreadyout_o)) begin
        assert (hresp_o == 1'b1);
        assert (hreadyout_o == 1'b1);
      end
      cover (state_q == ST_DATA && hreadyout_o && !hresp_o);
      cover (state_q == ST_ERR_C2 && hreadyout_o && hresp_o);
      cover (state_q == ST_XOR_WR && hreadyout_o && !hresp_o);
    end
  end
`endif

endmodule : ahb5_pio_ahb5_if
