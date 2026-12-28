// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Copyright (c) 2026 Mohamed AARAB
//
/// @file pio_ahb5_if.sv
/// @brief AMBA 5 AHB subordinate interface adapter for the PIO subsystem.
/// @details Translates pipelined AHB5 address/data phases onto the protocol-
///          agnostic `pio_bus_req_t` / `pio_bus_rsp_t` pulse-and-ack bus.
///
///          Key features:
///          - Single-cycle `valid` pulse per bus transfer, so wait states never
///            re-trigger destructive reads (RXF pop) or write pulses (TXF push).
///          - Passes full 14-bit address (`[13:12]` atomic alias + `[11:0]` CSR
///            offset) and byte write strobes (`HSIZE` = byte/halfword/word) to
///            `pio_subsys` / `pio_atomic_if`.
///          - Compliant 2-cycle AHB5 ERROR response on alignment/size/decode errors.

module pio_ahb5_if
  import pio_pkg::*;
#(
    parameter int unsigned ADDR_W = BUS_ADDR_W,  ///< [13:12] alias, [11:0] CSR offset.
    parameter int unsigned DATA_W = CFG_DATA_W,
    parameter int unsigned STRB_W = BUS_STRB_W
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

    // Protocol-Agnostic Peripheral Bus (connects to `pio_subsys`)
    output pio_bus_req_t      bus_req_o,
    input  pio_bus_rsp_t      bus_rsp_i
);

  // Elaboration-time parameter guards (byte strobes assume 32b; aliases need BUS_ADDR_W).
  if (DATA_W != 32) begin : gen_bad_data_w
    $error("pio_ahb5_if: DATA_W (%0d) must be 32", DATA_W);
  end
  if (ADDR_W < BUS_ADDR_W) begin : gen_bad_addr_w
    $error("pio_ahb5_if: ADDR_W (%0d) must be >= %0d", ADDR_W, BUS_ADDR_W);
  end

  // ---------------------------------------------------------------------------
  // Local constants & types
  // ---------------------------------------------------------------------------
  localparam logic [1:0] HTRANS_IDLE   = 2'b00;
  localparam logic [1:0] HTRANS_BUSY   = 2'b01;
  localparam logic [1:0] HTRANS_NONSEQ = 2'b10;
  localparam logic [1:0] HTRANS_SEQ    = 2'b11;

  localparam int unsigned BYTE_OFF_W = $clog2(STRB_W);

  typedef enum logic [1:0] {
    ST_IDLE   = 2'd0,
    ST_DATA   = 2'd1,
    ST_ERR_C1 = 2'd2,
    ST_ERR_C2 = 2'd3
  } ahb_state_e;

  // ---------------------------------------------------------------------------
  // Internal signals
  // ---------------------------------------------------------------------------
  ahb_state_e            state_q, state_d;
  logic                  addr_valid;
  logic                  size_or_align_err;
  logic                  addr_write_q;
  logic [BUS_ADDR_W-1:2] addr_word_q;
  logic [STRB_W-1:0]     wstrb_q;
  logic [STRB_W-1:0]     wstrb_calc;
  logic                  req_sent_q, req_sent_d;

  // Tie off informational AHB5 signals cleanly for strict lint (-Wall).
  logic _unused_ok;
  assign _unused_ok = &{1'b0, hburst_i, hprot_i, HTRANS_IDLE, HTRANS_BUSY};

  // Valid incoming AHB5 address phase targeted at this subordinate.
  assign addr_valid = hsel_i && hready_i &&
                      ((htrans_i == HTRANS_NONSEQ) || (htrans_i == HTRANS_SEQ));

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

  // ---------------------------------------------------------------------------
  // Peripheral bus request output (depends only on registered state + hwdata_i,
  // never on bus_rsp_i — keeps the AHB5 <-> subsystem path free of loops)
  // ---------------------------------------------------------------------------
  always_comb begin : p_bus_req_comb
    bus_req_o       = '0;
    bus_req_o.valid = (state_q == ST_DATA) && !req_sent_q;
    bus_req_o.write = addr_write_q;
    bus_req_o.addr  = {addr_word_q, 2'b00};
    bus_req_o.wdata = hwdata_i;
    bus_req_o.wstrb = addr_write_q ? wstrb_q : '0;
  end

  // ---------------------------------------------------------------------------
  // Next-state & AHB5 response logic
  //   Protocol invariant: a responder never asserts `ack` on a stalled cycle
  //   (`!(bus_rsp_i.ack && bus_rsp_i.stall)` when `bus_req_o.valid` is high).
  // ---------------------------------------------------------------------------
  always_comb begin : p_fsm_comb
    state_d     = state_q;
    req_sent_d  = req_sent_q;
    hreadyout_o = 1'b1;
    hresp_o     = 1'b0;
    hrdata_o    = '0;

    unique case (state_q)
      ST_IDLE: begin
        hreadyout_o = 1'b1;
        hresp_o     = 1'b0;
        req_sent_d  = 1'b0;
        if (addr_valid) begin
          state_d = size_or_align_err ? ST_ERR_C1 : ST_DATA;
        end
      end

      ST_DATA: begin
        hrdata_o = bus_rsp_i.rdata;

        if (!bus_rsp_i.ack) begin
          hreadyout_o = 1'b0;
          hresp_o     = 1'b0;
          state_d     = ST_DATA;
          if (!req_sent_q && !bus_rsp_i.stall) begin
            req_sent_d = 1'b1;
          end
        end else if (bus_rsp_i.error) begin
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
            state_d = size_or_align_err ? ST_ERR_C1 : ST_DATA;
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
          state_d = size_or_align_err ? ST_ERR_C1 : ST_DATA;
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
      wstrb_q      <= '0;
      req_sent_q   <= 1'b0;
    end else begin
      state_q    <= state_d;
      req_sent_q <= req_sent_d;
      if (addr_valid && hreadyout_o) begin
        addr_write_q <= hwrite_i;
        addr_word_q  <= haddr_i[BUS_ADDR_W-1:2];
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
      cover (state_q == ST_DATA && !hreadyout_o && !hresp_o);
    end
  end
`endif

endmodule : pio_ahb5_if
