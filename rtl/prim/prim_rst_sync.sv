// SPDX-License-Identifier: MIT
// Copyright (c) Mohamed AARAB
//
/// @file prim_rst_sync.sv
/// @brief 2-stage async-assert, sync-deassert active-low reset synchronizer with DFT bypass.

module prim_rst_sync #(
    parameter int unsigned STAGES = 2
) (
    input  logic clk_i,
    input  logic rst_ni,
    input  logic scan_mode_i,
    output logic rst_no
);

`ifdef TARGET_FPGA
  (* ASYNC_REG = "TRUE" *)
`endif
  logic [STAGES-1:0] sync_q;

  always_ff @(posedge clk_i or negedge rst_ni) begin : p_rst_sync
    if (!rst_ni) begin
      sync_q <= '0;
    end else begin
      sync_q <= {sync_q[STAGES-2:0], 1'b1};
    end
  end

  assign rst_no = scan_mode_i ? rst_ni : sync_q[STAGES-1];

endmodule : prim_rst_sync
