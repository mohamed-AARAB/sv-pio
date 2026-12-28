// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Copyright (c) Mohamed AARAB
//
/// @file tb_pio_zynq_ahb5_bist.sv
/// @brief Portable SV testbench for pio_zynq_ahb5_bist in SIM_FAST mode.

module tb_pio_zynq_ahb5_bist;

  logic clk;
  logic rst_n;
  logic bist_done;
  logic bist_pass;
  logic bist_fail;
  logic pio_heartbeat;
  logic [3:0] pio_pmod;
  logic       _unused_ok;
  assign _unused_ok = &{1'b0, pio_pmod};

  initial forever #5 clk = ~clk; // 100 MHz

  pio_zynq_ahb5_bist #(
      .SIM_FAST(1'b1)
  ) u_bist (
      .clk_i           (clk),
      .rst_ni          (rst_n),
      .bist_done_o     (bist_done),
      .bist_pass_o     (bist_pass),
      .bist_fail_o     (bist_fail),
      .pio_heartbeat_o (pio_heartbeat),
      .pio_pmod_o      (pio_pmod)
  );

  initial begin
    clk   = 0;
    rst_n = 0;
    #30;
    rst_n = 1;

    $display("[TB_BIST] Waiting for hardware BIST to complete...");
    @(posedge bist_done);

    #50;
    if (bist_pass && !bist_fail) begin
      $display("[PASS] Zynq-7010 Hardware BIST PASSED successfully!");
    end else begin
      $display("[FAIL] Zynq-7010 Hardware BIST FAILED (pass=%0b, fail=%0b)", bist_pass, bist_fail);
      $fatal(1, "BIST failed.");
    end

    // Verify heartbeat toggles at least 4 times
    begin
      int toggles = 0;
      logic last_hb;
      last_hb = pio_heartbeat;
      repeat (200) begin
        @(posedge clk);
        if (pio_heartbeat !== last_hb) begin
          toggles++;
          last_hb = pio_heartbeat;
        end
      end
      if (toggles >= 4) begin
        $display("[PASS] Heartbeat toggled %0d times successfully.", toggles);
      end else begin
        $display("[FAIL] Heartbeat did not toggle sufficiently (%0d toggles).", toggles);
        $fatal(1, "Heartbeat check failed.");
      end
    end

    $display("[TB_BIST] All BIST checks completed successfully.");
    $finish;
  end

endmodule : tb_pio_zynq_ahb5_bist
