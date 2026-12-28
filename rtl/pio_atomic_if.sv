// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Copyright (c) 2026 Mohamed AARAB
//
/// @file pio_atomic_if.sv
/// @brief Bus-agnostic RP2xxx atomic register alias engine.
/// @details Sits between any peripheral bus adapter (`pio_ahb5_if`,
///          `pio_axil_if`, `pio_apb_if`, …) and the PeakRDL `pio_csr` block.
///          Translates the upper 2 address bits `bus_req_i.addr[13:12]` into
///          per-bit write-enable masks or a 2-cycle read-modify-write:
///          - `2'b00` NORMAL (+0x0000): plain write (0 wait states).
///          - `2'b01` XOR    (+0x1000): 2-cycle RMW `reg ^= wdata` (1 wait state).
///          - `2'b10` SET    (+0x2000): 1-cycle bit-masked `reg |= wdata` (0 wait states).
///          - `2'b11` CLR    (+0x3000): 1-cycle bit-masked `reg &= ~wdata` (0 wait states).
///
///          When `ENABLE_ALIASES == 1'b0`, alias bits `[13:12]` are ignored and
///          all writes behave as NORMAL.

module pio_atomic_if
  import pio_pkg::*;
#(
    /// Enable RP2xxx atomic register aliases (+0x1000/+0x2000/+0x3000).
    parameter bit ENABLE_ALIASES = 1'b1
) (
    /// System clock (rising edge active).
    input  logic         clk_i,
    /// Active-low asynchronous reset.
    input  logic         rst_ni,

    /// Upstream bus-adapter request/response (14-bit address, byte strobes).
    input  pio_bus_req_t bus_req_i,
    output pio_bus_rsp_t bus_rsp_o,

    /// Downstream PeakRDL CSR passthrough request/response (12-bit address, bit enables).
    output reg_req_t     csr_req_o,
    input  reg_rsp_t     csr_rsp_i
);

  typedef enum logic [1:0] {
    ST_IDLE        = 2'd0,
    ST_XOR_RD_WAIT = 2'd1,
    ST_XOR_WR      = 2'd2
  } atomic_state_e;

  atomic_state_e            state_q, state_d;
  logic                     wr_sent_q, wr_sent_d;
  logic [CSR_ADDR_W-1:2]    xor_addr_q;
  logic [CFG_DATA_W-1:0]    xor_wdata_q;
  logic [BUS_STRB_W-1:0]    xor_wstrb_q;
  logic [CFG_DATA_W-1:0]    xor_rdata_q, xor_rdata_d;

  alias_e                   req_alias;
  logic                     is_xor_wr;
  logic [CFG_DATA_W-1:0]    in_byte_biten;
  logic [CFG_DATA_W-1:0]    xor_byte_biten;

  assign req_alias = alias_e'(bus_req_i.addr[CSR_ADDR_W+1:CSR_ADDR_W]);
  assign is_xor_wr = ENABLE_ALIASES && bus_req_i.valid && bus_req_i.write &&
                     (req_alias == ALIAS_XOR);

  // Expand 4-bit byte strobes into 32-bit per-bit write enable masks.
  always_comb begin : p_biten_expand
    for (int unsigned b = 0; b < BUS_STRB_W; b++) begin
      in_byte_biten[b*8+:8]  = {8{bus_req_i.wstrb[b]}};
      xor_byte_biten[b*8+:8] = {8{xor_wstrb_q[b]}};
    end
  end

  // ---------------------------------------------------------------------------
  // Downstream CSR request (depends ONLY on registered state + bus_req_i,
  // never on csr_rsp_i, preventing combinational loops across bus <-> CSR).
  // ---------------------------------------------------------------------------
  always_comb begin : p_csr_req_comb
    csr_req_o = '0;

    unique case (state_q)
      ST_IDLE: begin
        csr_req_o.valid = bus_req_i.valid;
        csr_req_o.addr  = {bus_req_i.addr[CSR_ADDR_W-1:2], 2'b00};

        if (ENABLE_ALIASES && bus_req_i.write) begin
          unique case (req_alias)
            ALIAS_XOR: begin
              // Phase 1 of atomic XOR: read current register value.
              csr_req_o.write  = 1'b0;
              csr_req_o.wdata  = '0;
              csr_req_o.wbiten = '0;
            end
            ALIAS_SET: begin
              csr_req_o.write  = 1'b1;
              csr_req_o.wdata  = '1;
              csr_req_o.wbiten = bus_req_i.wdata & in_byte_biten;
            end
            ALIAS_CLR: begin
              csr_req_o.write  = 1'b1;
              csr_req_o.wdata  = '0;
              csr_req_o.wbiten = bus_req_i.wdata & in_byte_biten;
            end
            default: begin
              csr_req_o.write  = 1'b1;
              csr_req_o.wdata  = bus_req_i.wdata;
              csr_req_o.wbiten = in_byte_biten;
            end
          endcase
        end else begin
          csr_req_o.write  = bus_req_i.write;
          csr_req_o.wdata  = bus_req_i.wdata;
          csr_req_o.wbiten = bus_req_i.write ? in_byte_biten : '0;
        end
      end

      ST_XOR_RD_WAIT: begin
        // Waiting for delayed CSR read ack; do not re-pulse valid.
        csr_req_o = '0;
      end

      ST_XOR_WR: begin
        // Phase 2 of atomic XOR: write back (old ^ wdata) under byte mask.
        csr_req_o.valid  = !wr_sent_q;
        csr_req_o.write  = 1'b1;
        csr_req_o.addr   = {xor_addr_q, 2'b00};
        csr_req_o.wdata  = xor_rdata_q ^ xor_wdata_q;
        csr_req_o.wbiten = xor_byte_biten;
      end

      default: begin
        csr_req_o = '0;
      end
    endcase
  end

  // ---------------------------------------------------------------------------
  // Upstream bus response & next-state logic
  // ---------------------------------------------------------------------------
  always_comb begin : p_bus_rsp_comb
    state_d     = state_q;
    wr_sent_d   = wr_sent_q;
    xor_rdata_d = xor_rdata_q;
    bus_rsp_o   = '0;

    unique case (state_q)
      ST_IDLE: begin
        if (is_xor_wr) begin
          bus_rsp_o.rdata = '0;
          if (csr_rsp_i.ack) begin
            if (csr_rsp_i.error) begin
              // Propagate read decode error immediately; skip write phase.
              bus_rsp_o.ack   = 1'b1;
              bus_rsp_o.error = 1'b1;
              state_d         = ST_IDLE;
            end else begin
              // 0-wait-state CSR read succeeded; proceed to XOR write next cycle.
              bus_rsp_o.ack   = 1'b0;
              bus_rsp_o.stall = 1'b0;
              xor_rdata_d     = csr_rsp_i.rdata;
              wr_sent_d       = 1'b0;
              state_d         = ST_XOR_WR;
            end
          end else if (!csr_rsp_i.stall) begin
            // CSR accepted read but has not acked yet.
            bus_rsp_o.ack   = 1'b0;
            bus_rsp_o.stall = 1'b0;
            state_d         = ST_XOR_RD_WAIT;
          end else begin
            // CSR stalled read; ask upstream adapter to hold/retry.
            bus_rsp_o.ack   = 1'b0;
            bus_rsp_o.stall = 1'b1;
            state_d         = ST_IDLE;
          end
        end else begin
          // Transparent pass-through for NORMAL, SET, CLR, and all reads.
          bus_rsp_o = csr_rsp_i;
          state_d   = ST_IDLE;
        end
      end

      ST_XOR_RD_WAIT: begin
        bus_rsp_o.stall = 1'b1;
        if (csr_rsp_i.ack) begin
          if (csr_rsp_i.error) begin
            bus_rsp_o.ack   = 1'b1;
            bus_rsp_o.error = 1'b1;
            state_d         = ST_IDLE;
          end else begin
            xor_rdata_d = csr_rsp_i.rdata;
            wr_sent_d   = 1'b0;
            state_d     = ST_XOR_WR;
          end
        end
      end

      ST_XOR_WR: begin
        bus_rsp_o.ack   = csr_rsp_i.ack;
        bus_rsp_o.rdata = csr_rsp_i.rdata;
        bus_rsp_o.error = csr_rsp_i.error;
        bus_rsp_o.stall = 1'b1;

        if (csr_rsp_i.ack) begin
          wr_sent_d = 1'b0;
          state_d   = ST_IDLE;
        end else if (!wr_sent_q && !csr_rsp_i.stall) begin
          wr_sent_d = 1'b1;
        end
      end

      default: begin
        state_d   = ST_IDLE;
        wr_sent_d = 1'b0;
      end
    endcase
  end

  // ---------------------------------------------------------------------------
  // State & XOR RMW capture registers
  // ---------------------------------------------------------------------------
  always_ff @(posedge clk_i or negedge rst_ni) begin : p_atomic_seq
    if (!rst_ni) begin
      state_q     <= ST_IDLE;
      wr_sent_q   <= 1'b0;
      xor_addr_q  <= '0;
      xor_wdata_q <= '0;
      xor_wstrb_q <= '0;
      xor_rdata_q <= '0;
    end else begin
      state_q     <= state_d;
      wr_sent_q   <= wr_sent_d;
      xor_rdata_q <= xor_rdata_d;
      if ((state_q == ST_IDLE) && is_xor_wr && !csr_rsp_i.stall) begin
        xor_addr_q  <= bus_req_i.addr[CSR_ADDR_W-1:2];
        xor_wdata_q <= bus_req_i.wdata;
        xor_wstrb_q <= bus_req_i.wstrb;
      end
    end
  end

  // ---------------------------------------------------------------------------
  // Formal Protocol Properties
  // ---------------------------------------------------------------------------
`ifdef FORMAL
  logic f_past_valid;
  initial f_past_valid = 1'b0;
  always_ff @(posedge clk_i) f_past_valid <= 1'b1;

  // Protocol assumption: downstream CSR never acks while stalling.
  always_comb begin
    assume (!(csr_rsp_i.ack && csr_rsp_i.stall));
  end

  // Reset invariant: starts in ST_IDLE with no pending write.
  always_ff @(posedge clk_i) begin
    if (f_past_valid && !$past(rst_ni)) begin
      assert (state_q == ST_IDLE);
      assert (!wr_sent_q);
    end
  end

  // Functional invariants during active operation.
  always_comb begin
    if (rst_ni) begin
      // Phase 1 of XOR never issues a CSR write.
      if ((state_q == ST_IDLE) && is_xor_wr) begin
        assert (csr_req_o.valid && !csr_req_o.write);
      end
      // Phase 2 of XOR writes back (xor_rdata_q ^ xor_wdata_q).
      if ((state_q == ST_XOR_WR) && !wr_sent_q) begin
        assert (csr_req_o.valid && csr_req_o.write);
        assert (csr_req_o.wdata == (xor_rdata_q ^ xor_wdata_q));
      end
      // SET writes all-ones masked by wdata; CLR writes all-zeros masked by wdata.
      if (ENABLE_ALIASES && (state_q == ST_IDLE) && bus_req_i.valid && bus_req_i.write) begin
        if (req_alias == ALIAS_SET) begin
          assert (csr_req_o.wdata == 32'hFFFF_FFFF);
        end
        if (req_alias == ALIAS_CLR) begin
          assert (csr_req_o.wdata == 32'h0000_0000);
        end
      end
    end
  end

  always_ff @(posedge clk_i) begin
    if (f_past_valid && rst_ni && $past(rst_ni)) begin
      cover (state_q == ST_XOR_WR && bus_rsp_o.ack && !bus_rsp_o.error);
      cover (state_q == ST_IDLE && ENABLE_ALIASES && bus_req_i.valid &&
             bus_req_i.write && req_alias == ALIAS_SET && bus_rsp_o.ack);
      cover (state_q == ST_IDLE && ENABLE_ALIASES && bus_req_i.valid &&
             bus_req_i.write && req_alias == ALIAS_CLR && bus_rsp_o.ack);
    end
  end
`endif

endmodule : pio_atomic_if
