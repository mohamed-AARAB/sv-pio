// SPDX-License-Identifier: MIT
// Copyright (c) Mohamed AARAB
//
/// @file ahb5_pio_ahb5_if.sv
/// @brief AMBA 5 AHB subordinate interface adapter for ahb5_pio.
/// @details Translates pipelined AHB5 address/data phases onto the internal
///          protocol-agnostic `reg_req_t` / `reg_rsp_t` bus.
///          Supports configurable byte write strobes, wait states via HREADYOUT,
///          2-cycle AHB5 ERROR responses, and optional TrustZone HNONSEC.

module ahb5_pio_ahb5_if
  import ahb5_pio_pkg::*;
#(
    parameter int unsigned ADDR_W = ahb5_pio_pkg::CFG_ADDR_W,
    parameter int unsigned DATA_W = ahb5_pio_pkg::CFG_DATA_W,
    parameter int unsigned STRB_W = DATA_W / 8
) (
    /// System clock (rising edge active).
    input  logic              clk_i,
    /// Active-low reset (async_low).
    input  logic              rst_ni,

    // AMBA 5 AHB Subordinate Interface
    /// Subordinate select.
    input  logic              hsel_i,
    /// Transfer type (2'b00=IDLE, 2'b01=BUSY, 2'b10=NONSEQ, 2'b11=SEQ).
    input  logic [1:0]        htrans_i,
    /// Transfer ready input from interconnect mux.
    input  logic              hready_i,
    /// Transfer direction (1=write, 0=read).
    input  logic              hwrite_i,
    /// Transfer size (2^hsize_i bytes).
    input  logic [2:0]        hsize_i,
    /// Burst type (informational for single/burst CSR transfers).
    input  logic [2:0]        hburst_i,
    /// Protection control signals.
    input  logic [3:0]        hprot_i,
    /// Byte address bus.
    input  logic [ADDR_W-1:0] haddr_i,
    /// Write data bus (valid in data phase).
    input  logic [DATA_W-1:0] hwdata_i,
    /// Read data bus (valid in data phase when HREADYOUT=1).
    output logic [DATA_W-1:0] hrdata_o,
    /// Subordinate ready output (0 inserts wait states).
    output logic              hreadyout_o,
    /// Transfer response (0=OKAY, 1=ERROR; 2-cycle protocol on error).
    output logic              hresp_o,

    // Internal Protocol-Agnostic Register Bus
    /// Outgoing request to CSR / core.
    output reg_req_t          reg_req_o,
    /// Incoming response from CSR / core.
    input  reg_rsp_t          reg_rsp_i
);

  // ---------------------------------------------------------------------------
  // Local constants & types
  // ---------------------------------------------------------------------------
  localparam logic [1:0] HTRANS_IDLE   = 2'b00;
  localparam logic [1:0] HTRANS_BUSY   = 2'b01;
  localparam logic [1:0] HTRANS_NONSEQ = 2'b10;
  localparam logic [1:0] HTRANS_SEQ    = 2'b11;

  localparam int unsigned MAX_HSIZE = $clog2(STRB_W);
  localparam int unsigned BYTE_OFF_W = $clog2(STRB_W);

  typedef enum logic [1:0] {
    ST_IDLE    = 2'b00,
    ST_DATA    = 2'b01,
    ST_ERR_C1  = 2'b10,
    ST_ERR_C2  = 2'b11
  } ahb_state_e;

  // ---------------------------------------------------------------------------
  // Internal signals
  // ---------------------------------------------------------------------------
  ahb_state_e state_q, state_d;
  logic              addr_valid;
  logic              size_or_align_err;
  logic              addr_write_q;
  logic [ADDR_W-1:0] addr_q;
  logic [STRB_W-1:0] wstrb_q;
  logic [STRB_W-1:0] wstrb_calc;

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
    wstrb_calc        = '1;

    if ({29'd0, hsize_i} > MAX_HSIZE) begin
      size_or_align_err = 1'b1;
    end else begin
      unique case (hsize_i)
        3'd0: begin
          size_or_align_err = 1'b0;
        end
        3'd1: begin
          size_or_align_err = haddr_i[0];
        end
        3'd2: begin
          size_or_align_err = |haddr_i[1:0];
        end
        default: begin
          size_or_align_err = 1'b1;
        end
      endcase
    end

    wstrb_calc = '0;
    if (!size_or_align_err) begin
      unique case (hsize_i)
        3'd0:    wstrb_calc = { {(STRB_W - 1) {1'b0}}, 1'b1} << haddr_i[BYTE_OFF_W-1:0];
        3'd1:    wstrb_calc = { {(STRB_W - 2) {1'b0}}, 2'b11} << {haddr_i[BYTE_OFF_W-1:1], 1'b0};
        3'd2:    wstrb_calc = 4'b1111;
        default: wstrb_calc = '0;
      endcase
    end
  end

  // ---------------------------------------------------------------------------
  // Next-state & output logic (AHB5 pipelined data phase + 2-cycle ERROR)
  // ---------------------------------------------------------------------------
  always_comb begin : p_fsm_comb
    state_d     = state_q;
    hreadyout_o = 1'b1;
    hresp_o     = 1'b0;
    hrdata_o    = '0;

    reg_req_o        = '0;
    reg_req_o.addr   = addr_q;
    reg_req_o.write  = addr_write_q;
    reg_req_o.wdata  = hwdata_i;
    reg_req_o.wstrb  = addr_write_q ? wstrb_q : '0;

    unique case (state_q)
      ST_IDLE: begin
        hreadyout_o = 1'b1;
        hresp_o     = 1'b0;
        if (addr_valid) begin
          state_d = size_or_align_err ? ST_ERR_C1 : ST_DATA;
        end
      end

      ST_DATA: begin
        reg_req_o.valid = 1'b1;
        hrdata_o        = reg_rsp_i.rdata;
        if (!reg_rsp_i.ready) begin
          hreadyout_o = 1'b0;
          hresp_o     = 1'b0;
          state_d     = ST_DATA;
        end else if (reg_rsp_i.error) begin
          // Cycle 1 of 2-cycle AHB5 ERROR response: HRESP=1, HREADYOUT=0
          hreadyout_o = 1'b0;
          hresp_o     = 1'b1;
          state_d     = ST_ERR_C2;
        end else begin
          hreadyout_o = 1'b1;
          hresp_o     = 1'b0;
          if (addr_valid) begin
            state_d = size_or_align_err ? ST_ERR_C1 : ST_DATA;
          end else begin
            state_d = ST_IDLE;
          end
        end
      end

      ST_ERR_C1: begin
        // Cycle 1 of address-phase detected error: HRESP=1, HREADYOUT=0
        hreadyout_o = 1'b0;
        hresp_o     = 1'b1;
        state_d     = ST_ERR_C2;
      end

      ST_ERR_C2: begin
        // Cycle 2 of 2-cycle AHB5 ERROR response: HRESP=1, HREADYOUT=1
        hreadyout_o = 1'b1;
        hresp_o     = 1'b1;
        if (addr_valid) begin
          state_d = size_or_align_err ? ST_ERR_C1 : ST_DATA;
        end else begin
          state_d = ST_IDLE;
        end
      end

      default: begin
        state_d = ST_IDLE;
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
      addr_q       <= '0;
      wstrb_q      <= '0;
    end else begin
      state_q <= state_d;
      if (addr_valid && hreadyout_o) begin
        addr_write_q <= hwrite_i;
        addr_q       <= haddr_i;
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

  // Reset invariants: AHB5 subordinate must exit reset with HREADYOUT=1 and HRESP=0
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
      // Cover reachability of normal completion and 2-cycle ERROR completion
      cover (state_q == ST_DATA && hreadyout_o && !hresp_o);
      cover (state_q == ST_ERR_C2 && hreadyout_o && hresp_o);
    end
  end
`endif

endmodule : ahb5_pio_ahb5_if
