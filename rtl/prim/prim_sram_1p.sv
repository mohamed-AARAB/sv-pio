// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Copyright (c) Mohamed AARAB
//
/// @file prim_sram_1p.sv
/// @brief Single-port synchronous SRAM wrapper with byte write enables.
/// @details Infers Block RAM on Xilinx 7-series (`TARGET_FPGA`); hook a foundry
///          SRAM compiler macro inside `TARGET_ASIC` for silicon implementation.

module prim_sram_1p #(
    parameter int unsigned DEPTH  = 256,
    parameter int unsigned DATA_W = 32,
    parameter int unsigned STRB_W = DATA_W / 8,
    parameter int unsigned ADDR_W = unsigned'($clog2(DEPTH))
) (
    input  logic              clk_i,
    input  logic              req_i,
    input  logic              we_i,
    input  logic [ADDR_W-1:0] addr_i,
    input  logic [DATA_W-1:0] wdata_i,
    input  logic [STRB_W-1:0] wstrb_i,
    output logic [DATA_W-1:0] rdata_o
);

  if ((DEPTH < 2) || ((DEPTH & (DEPTH - 1)) != 0)) begin : gen_bad_depth
    $error("prim_sram_1p: DEPTH (%0d) must be a power of 2 and >= 2", DEPTH);
  end
  if ((DATA_W < 8) || ((DATA_W % 8) != 0)) begin : gen_bad_data_w
    $error("prim_sram_1p: DATA_W (%0d) must be a non-zero multiple of 8", DATA_W);
  end

`ifdef TARGET_ASIC
  // TODO: Instantiate foundry SRAM macro (e.g., OpenRAM / sky130_sram_*)
  // Behavioral fallback retained so generic ASIC lint/sim runs out of the box.
`endif

`ifdef TARGET_FPGA
  (* ram_style = "block" *)
`endif
  logic [DATA_W-1:0] mem[DEPTH];

  always_ff @(posedge clk_i) begin : p_sram
    if (req_i) begin
      if (we_i) begin
        for (int unsigned b = 0; b < STRB_W; b++) begin
          if (wstrb_i[b]) begin
            mem[addr_i][b*8+:8] <= wdata_i[b*8+:8];
          end
        end
      end
      rdata_o <= mem[addr_i];
    end
  end

endmodule : prim_sram_1p
