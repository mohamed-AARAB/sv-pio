// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Copyright (c) Mohamed AARAB
//
/// @file pio_imem.sv
/// @brief Shared 32 x 16-bit PIO instruction memory (1W / 4 async R).
/// @details Implemented as a flip-flop array + combinational read muxes so all
///          four state machines can fetch instructions concurrently in 0 cycles.
///          512 flip-flops is small on both Xilinx 7-series and ASIC, whereas
///          Block RAM only offers 2 synchronous read ports and would not fit.

module pio_imem
  import ahb5_pio_pkg::*;
#(
    parameter int unsigned DEPTH  = ahb5_pio_pkg::IMEM_DEPTH,
    parameter int unsigned NUM_RD = ahb5_pio_pkg::NUM_SM,
    parameter int unsigned ADDR_W = $clog2(DEPTH)
) (
    input  logic                     clk_i,
    input  logic                     rst_ni,

    // Single synchronous write port (from CSR INSTR_MEM[0..31])
    input  logic                     we_i,
    input  logic [ADDR_W-1:0]        waddr_i,
    input  logic [15:0]              wdata_i,

    // Concurrent asynchronous read ports (one per state machine)
    input  logic [NUM_RD-1:0][ADDR_W-1:0] raddr_i,
    output logic [NUM_RD-1:0][15:0]       rdata_o
);

  // Elaboration-time parameter guard (VHDL analogy: assert in a generate block).
  if ((DEPTH < 2) || ((DEPTH & (DEPTH - 1)) != 0)) begin : gen_bad_depth
    $error("pio_imem: DEPTH (%0d) must be a power of 2 and >= 2", DEPTH);
  end

  logic [15:0] mem_q [DEPTH];

  always_ff @(posedge clk_i or negedge rst_ni) begin : p_imem_seq
    if (!rst_ni) begin
      for (int unsigned i = 0; i < DEPTH; i++) begin
        mem_q[i] <= 16'h0000;
      end
    end else if (we_i) begin
      mem_q[waddr_i] <= wdata_i;
    end
  end

  always_comb begin : p_imem_rd
    for (int unsigned p = 0; p < NUM_RD; p++) begin
      rdata_o[p] = mem_q[raddr_i[p]];
    end
  end

endmodule : pio_imem
