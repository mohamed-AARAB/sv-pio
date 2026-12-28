// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Copyright (c) 2026 Mohamed AARAB
//
/// @file pio_axil_if.sv
/// @brief AMBA 4 AXI4-Lite subordinate interface adapter for the PIO subsystem.
/// @details Translates AXI4-Lite read and write channels onto the protocol-
///          agnostic `pio_bus_req_t` / `pio_bus_rsp_t` pulse-and-ack bus.
///
///          Key features:
///          - Independent capture flops for AW, W, and AR channels so AW and W
///            may arrive in any order (AW before W, W before AW, or same cycle)
///            with zero combinational `valid -> ready` loops.
///          - Single-cycle `valid` pulse per bus transfer, so multi-cycle ops
///            (e.g. atomic XOR RMW) never re-trigger side effects.
///          - Round-robin arbitration between concurrent read and write
///            requests while idle.
///          - Maps `bus_rsp_i.error` to AXI4-Lite `SLVERR` (`2'b10`) vs `OKAY`
///            (`2'b00`), holding response channels stable until ready.

module pio_axil_if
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

    // AMBA 4 AXI4-Lite Subordinate Interface — Write Address Channel
    input  logic [ADDR_W-1:0] awaddr_i,
    input  logic [2:0]        awprot_i,
    input  logic              awvalid_i,
    output logic              awready_o,

    // AMBA 4 AXI4-Lite Subordinate Interface — Write Data Channel
    input  logic [DATA_W-1:0] wdata_i,
    input  logic [STRB_W-1:0] wstrb_i,
    input  logic              wvalid_i,
    output logic              wready_o,

    // AMBA 4 AXI4-Lite Subordinate Interface — Write Response Channel
    output logic [1:0]        bresp_o,
    output logic              bvalid_o,
    input  logic              bready_i,

    // AMBA 4 AXI4-Lite Subordinate Interface — Read Address Channel
    input  logic [ADDR_W-1:0] araddr_i,
    input  logic [2:0]        arprot_i,
    input  logic              arvalid_i,
    output logic              arready_o,

    // AMBA 4 AXI4-Lite Subordinate Interface — Read Data Channel
    output logic [DATA_W-1:0] rdata_o,
    output logic [1:0]        rresp_o,
    output logic              rvalid_o,
    input  logic              rready_i,

    // Protocol-Agnostic Peripheral Bus (connects to `pio_subsys`)
    output pio_bus_req_t      bus_req_o,
    input  pio_bus_rsp_t      bus_rsp_i
);

  // Elaboration-time parameter guards (byte strobes assume 32b; aliases need BUS_ADDR_W).
  if (DATA_W != 32) begin : gen_bad_data_w
    $error("pio_axil_if: DATA_W (%0d) must be 32", DATA_W);
  end
  if (ADDR_W < BUS_ADDR_W) begin : gen_bad_addr_w
    $error("pio_axil_if: ADDR_W (%0d) must be >= %0d", ADDR_W, BUS_ADDR_W);
  end

  // ---------------------------------------------------------------------------
  // Local constants & types
  // ---------------------------------------------------------------------------
  localparam logic [1:0] RESP_OKAY   = 2'b00;
  localparam logic [1:0] RESP_SLVERR = 2'b10;

  typedef enum logic [2:0] {
    ST_IDLE   = 3'd0,
    ST_WR_REQ = 3'd1,
    ST_WR_RSP = 3'd2,
    ST_RD_REQ = 3'd3,
    ST_RD_RSP = 3'd4
  } axil_state_e;

  // ---------------------------------------------------------------------------
  // Internal signals
  // ---------------------------------------------------------------------------
  axil_state_e           state_q, state_d;
  logic                  req_sent_q, req_sent_d;
  logic                  last_was_wr_q, last_was_wr_d;

  // Independent AW / W / AR capture registers
  logic                  aw_seen_q;
  logic [BUS_ADDR_W-1:2] aw_addr_q;
  logic                  w_seen_q;
  logic [DATA_W-1:0]     w_data_q;
  logic [STRB_W-1:0]     w_strb_q;
  logic                  ar_seen_q;
  logic [BUS_ADDR_W-1:2] ar_addr_q;

  // Response holding registers
  logic [1:0]            bresp_q, bresp_d;
  logic [DATA_W-1:0]     rdata_q, rdata_d;
  logic [1:0]            rresp_q, rresp_d;

  logic                  wr_clear;
  logic                  rd_clear;
  logic                  wr_pending;
  logic                  rd_pending;

  // Tie off informational AXI4-Lite signals and unused address bits for strict lint.
  logic _unused_ok;
  assign _unused_ok = &{1'b0, awprot_i, arprot_i, awaddr_i, araddr_i};

  // Ready outputs depend strictly on registered state (no valid -> ready loops).
  assign awready_o = !aw_seen_q;
  assign wready_o  = !w_seen_q;
  assign arready_o = !ar_seen_q;

  // Response outputs driven from registered state and holding flops.
  assign bvalid_o  = (state_q == ST_WR_RSP);
  assign bresp_o   = bresp_q;
  assign rvalid_o  = (state_q == ST_RD_RSP);
  assign rdata_o   = rdata_q;
  assign rresp_o   = rresp_q;

  assign wr_pending = aw_seen_q && w_seen_q;
  assign rd_pending = ar_seen_q;

  // ---------------------------------------------------------------------------
  // Peripheral bus request output (depends only on registered state, never on
  // bus_rsp_i — keeps the AXI4-Lite <-> subsystem path free of UNOPTFLAT loops)
  // ---------------------------------------------------------------------------
  always_comb begin : p_bus_req_comb
    bus_req_o = '0;
    if ((state_q == ST_WR_REQ) && !req_sent_q) begin
      bus_req_o.valid = 1'b1;
      bus_req_o.write = 1'b1;
      bus_req_o.addr  = {aw_addr_q, 2'b00};
      bus_req_o.wdata = w_data_q;
      bus_req_o.wstrb = w_strb_q;
    end else if ((state_q == ST_RD_REQ) && !req_sent_q) begin
      bus_req_o.valid = 1'b1;
      bus_req_o.write = 1'b0;
      bus_req_o.addr  = {ar_addr_q, 2'b00};
      bus_req_o.wdata = '0;
      bus_req_o.wstrb = '0;
    end
  end

  // ---------------------------------------------------------------------------
  // Next-state & response latch logic
  // ---------------------------------------------------------------------------
  always_comb begin : p_fsm_comb
    state_d       = state_q;
    req_sent_d    = req_sent_q;
    last_was_wr_d = last_was_wr_q;
    bresp_d       = bresp_q;
    rdata_d       = rdata_q;
    rresp_d       = rresp_q;
    wr_clear      = 1'b0;
    rd_clear      = 1'b0;

    unique case (state_q)
      ST_IDLE: begin
        req_sent_d = 1'b0;
        if (wr_pending && rd_pending) begin
          if (last_was_wr_q) begin
            state_d       = ST_RD_REQ;
            last_was_wr_d = 1'b0;
          end else begin
            state_d       = ST_WR_REQ;
            last_was_wr_d = 1'b1;
          end
        end else if (wr_pending) begin
          state_d       = ST_WR_REQ;
          last_was_wr_d = 1'b1;
        end else if (rd_pending) begin
          state_d       = ST_RD_REQ;
          last_was_wr_d = 1'b0;
        end
      end

      ST_WR_REQ: begin
        if (bus_rsp_i.ack) begin
          state_d    = ST_WR_RSP;
          req_sent_d = 1'b0;
          bresp_d    = bus_rsp_i.error ? RESP_SLVERR : RESP_OKAY;
          wr_clear   = 1'b1;
        end else if (!req_sent_q && !bus_rsp_i.stall) begin
          req_sent_d = 1'b1;
        end
      end

      ST_WR_RSP: begin
        if (bready_i) begin
          state_d = ST_IDLE;
        end
      end

      ST_RD_REQ: begin
        if (bus_rsp_i.ack) begin
          state_d    = ST_RD_RSP;
          req_sent_d = 1'b0;
          rdata_d    = bus_rsp_i.rdata;
          rresp_d    = bus_rsp_i.error ? RESP_SLVERR : RESP_OKAY;
          rd_clear   = 1'b1;
        end else if (!req_sent_q && !bus_rsp_i.stall) begin
          req_sent_d = 1'b1;
        end
      end

      ST_RD_RSP: begin
        if (rready_i) begin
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
  // State, channel capture & response holding registers
  // ---------------------------------------------------------------------------
  always_ff @(posedge clk_i or negedge rst_ni) begin : p_fsm_seq
    if (!rst_ni) begin
      state_q       <= ST_IDLE;
      req_sent_q    <= 1'b0;
      last_was_wr_q <= 1'b0;
      aw_seen_q     <= 1'b0;
      aw_addr_q     <= '0;
      w_seen_q      <= 1'b0;
      w_data_q      <= '0;
      w_strb_q      <= '0;
      ar_seen_q     <= 1'b0;
      ar_addr_q     <= '0;
      bresp_q       <= RESP_OKAY;
      rdata_q       <= '0;
      rresp_q       <= RESP_OKAY;
    end else begin
      state_q       <= state_d;
      req_sent_q    <= req_sent_d;
      last_was_wr_q <= last_was_wr_d;
      bresp_q       <= bresp_d;
      rdata_q       <= rdata_d;
      rresp_q       <= rresp_d;

      // Write Address capture
      if (wr_clear) begin
        aw_seen_q <= 1'b0;
      end else if (awvalid_i && awready_o) begin
        aw_seen_q <= 1'b1;
        aw_addr_q <= awaddr_i[BUS_ADDR_W-1:2];
      end

      // Write Data capture
      if (wr_clear) begin
        w_seen_q <= 1'b0;
      end else if (wvalid_i && wready_o) begin
        w_seen_q <= 1'b1;
        w_data_q <= wdata_i;
        w_strb_q <= wstrb_i;
      end

      // Read Address capture
      if (rd_clear) begin
        ar_seen_q <= 1'b0;
      end else if (arvalid_i && arready_o) begin
        ar_seen_q <= 1'b1;
        ar_addr_q <= araddr_i[BUS_ADDR_W-1:2];
      end
    end
  end

  // ---------------------------------------------------------------------------
  // Protocol Assertions (Formal)
  // ---------------------------------------------------------------------------
`ifdef FORMAL
  logic f_past_valid;
  initial f_past_valid = 1'b0;
  always_ff @(posedge clk_i) f_past_valid <= 1'b1;

  // Reset invariants: AXI4-Lite subordinate must exit reset with BVALID=0 and RVALID=0.
  always_ff @(posedge clk_i) begin
    if (f_past_valid && !$past(rst_ni)) begin
      assert (!bvalid_o);
      assert (!rvalid_o);
    end
  end

  // AXI4-Lite response stability & cover properties.
  always_ff @(posedge clk_i) begin
    if (f_past_valid && rst_ni && $past(rst_ni)) begin
      // Write response stability: once BVALID is high, hold BVALID and BRESP until BREADY.
      if ($past(bvalid_o) && !$past(bready_i)) begin
        assert (bvalid_o == 1'b1);
        assert (bresp_o == $past(bresp_o));
      end

      // Read response stability: once RVALID is high, hold RVALID, RDATA and RRESP until RREADY.
      if ($past(rvalid_o) && !$past(rready_i)) begin
        assert (rvalid_o == 1'b1);
        assert (rdata_o == $past(rdata_o));
        assert (rresp_o == $past(rresp_o));
      end

      // Reachability covers for completed write and read transactions.
      cover (bvalid_o && bready_i);
      cover (rvalid_o && rready_i);
    end
  end
`endif

endmodule : pio_axil_if
