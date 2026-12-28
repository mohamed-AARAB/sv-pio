// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Copyright (c) 2026 Mohamed AARAB
//
/// @file tb_pio_zynq_axil_bist.sv
/// @brief Portable SV testbench for pio_zynq_axil_bist in SIM_FAST mode.

module tb_pio_zynq_axil_bist;

  logic       clk;
  logic       rst_n;
  logic       led_pass;
  logic       led_fail;
  logic       led_done;
  logic       led_pio;
  logic [3:0] pio_gpio;
  logic       _unused_ok;
  assign _unused_ok = &{1'b0, pio_gpio};

  initial forever #5 clk = ~clk;  // 100 MHz

  pio_zynq_axil_bist #(
      .SIM_FAST(1'b1)
  ) u_bist (
      .clk_i     (clk),
      .rst_ni    (rst_n),
      .led_pass_o(led_pass),
      .led_fail_o(led_fail),
      .led_done_o(led_done),
      .led_pio_o (led_pio),
      .pio_gpio_o(pio_gpio)
  );

  // Watchdog timeout
  initial begin
    #100_000;
    $display("[FAIL] Timeout waiting for AXI4-Lite BIST completion.");
    $fatal(1, "BIST timeout.");
  end

  initial begin
    clk   = 1'b0;
    rst_n = 1'b0;
    #30;
    rst_n = 1'b1;

    $display("[TB_BIST] Waiting for AXI4-Lite hardware BIST to complete...");
    @(posedge led_done);

    #50;
    if (led_pass && !led_fail) begin
      $display("[PASS] Zynq-7000 AXI4-Lite Hardware BIST PASSED successfully!");
    end else begin
      $display("[FAIL] Zynq-7000 AXI4-Lite Hardware BIST FAILED (pass=%0b, fail=%0b)",
               led_pass, led_fail);
      $fatal(1, "BIST failed.");
    end

    // Verify Phase 2 heartbeat toggles at least 4 times
    begin
      int   toggles = 0;
      logic last_hb;
      last_hb = led_pio;
      repeat (400) begin
        @(posedge clk);
        if (led_pio !== last_hb) begin
          toggles++;
          last_hb = led_pio;
        end
      end
      if (toggles >= 4) begin
        $display("[PASS] Heartbeat toggled %0d times successfully.", toggles);
      end else begin
        $display("[FAIL] Heartbeat did not toggle sufficiently (%0d toggles).", toggles);
        $fatal(1, "Heartbeat check failed.");
      end
    end

    $display("[TB_BIST] All AXI4-Lite BIST checks completed successfully.");
    $finish;
  end

endmodule : tb_pio_zynq_axil_bist
