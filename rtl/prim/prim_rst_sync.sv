// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Copyright (c) Mohamed AARAB
//
/// @file prim_rst_sync.sv
/// @brief Multi-stage async-assert, sync-deassert active-low reset synchronizer.
/// @details On FPGA (`TARGET_FPGA`), `scan_mode_i` is unused (no glitch-prone
///          mux on the reset net). On ASIC (`TARGET_ASIC`), `scan_mode_i` bypasses
///          the synchronizer for DFT scan-chain testability.

module prim_rst_sync #(
    parameter int unsigned STAGES = 2
) (
    input  logic clk_i,
    input  logic rst_ni,
    input  logic scan_mode_i,
    output logic rst_no
);

  if (STAGES < 2) begin : gen_bad_stages
    $error("prim_rst_sync: STAGES (%0d) must be >= 2", STAGES);
  end

`ifdef TARGET_FPGA
  (* ASYNC_REG = "TRUE", SHREG_EXTRACT = "NO" *)
`elsif TARGET_ASIC
  (* keep = "true" *)
`endif
  logic [STAGES-1:0] sync_q;

  always_ff @(posedge clk_i or negedge rst_ni) begin : p_rst_sync
    if (!rst_ni) begin
      sync_q <= '0;
    end else begin
      sync_q <= {sync_q[STAGES-2:0], 1'b1};
    end
  end

`ifdef TARGET_FPGA
  // Avoid placing a combinational LUT mux on the asynchronous reset tree in FPGA.
  logic _unused_scan;
  assign _unused_scan = scan_mode_i;
  assign rst_no       = sync_q[STAGES-1];
`else
  assign rst_no = scan_mode_i ? rst_ni : sync_q[STAGES-1];
`endif

endmodule : prim_rst_sync
