// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Copyright (c) Mohamed AARAB
//
/// @file prim_cdc_2ff.sv
/// @brief Parameterized multi-stage flip-flop CDC synchronizer (FPGA + ASIC).

module prim_cdc_2ff #(
    parameter int unsigned        WIDTH     = 1,
    parameter int unsigned        STAGES    = 2,
    parameter logic [WIDTH-1:0]   RESET_VAL = '0
) (
    input  logic             clk_i,
    input  logic             rst_ni,
    input  logic [WIDTH-1:0] d_i,
    output logic [WIDTH-1:0] q_o
);

  // Elaboration-time parameter guards.
  if (WIDTH < 1) begin : gen_bad_width
    $error("prim_cdc_2ff: WIDTH (%0d) must be >= 1", WIDTH);
  end
  if (STAGES < 2) begin : gen_bad_stages
    $error("prim_cdc_2ff: STAGES (%0d) must be >= 2 for metastability protection", STAGES);
  end

  // Prevent SRL16E inference on Xilinx 7-series and keep sync flops intact in ASIC/Yosys.
`ifdef TARGET_FPGA
  (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *)
`elsif TARGET_ASIC
  (* keep = "true" *)
`endif
  logic [STAGES-1:0][WIDTH-1:0] sync_q;

  always_ff @(posedge clk_i or negedge rst_ni) begin : p_cdc_sync
    if (!rst_ni) begin
      for (int unsigned i = 0; i < STAGES; i++) begin
        sync_q[i] <= RESET_VAL;
      end
    end else begin
      sync_q[0] <= d_i;
      for (int unsigned i = 1; i < STAGES; i++) begin
        sync_q[i] <= sync_q[i-1];
      end
    end
  end

  assign q_o = sync_q[STAGES-1];

endmodule : prim_cdc_2ff
