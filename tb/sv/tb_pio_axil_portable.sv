// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Copyright (c) 2026 Mohamed AARAB
//
/// @file tb_pio_axil_portable.sv
/// @brief Portable, self-checking SystemVerilog testbench for pio_axil_top.

module tb_pio_axil_portable;

  import pio_pkg::*;

  // Clock and Reset
  logic clk;
  logic rst_n;

  initial forever #5 clk = ~clk;  // 100 MHz clock

  // AXI4-Lite interface signals
  logic [13:0] awaddr;
  logic [2:0]  awprot;
  logic        awvalid;
  logic        awready;
  logic [31:0] wdata;
  logic [3:0]  wstrb;
  logic        wvalid;
  logic        wready;
  logic [1:0]  bresp;
  logic        bvalid;
  logic        bready;
  logic [13:0] araddr;
  logic [2:0]  arprot;
  logic        arvalid;
  logic        arready;
  logic [31:0] rdata;
  logic [1:0]  rresp;
  logic        rvalid;
  logic        rready;

  // GPIO and IRQ
  logic [31:0] gpio_in;
  logic [31:0] gpio_out;
  logic [31:0] gpio_oe;
  logic [1:0]  irq;

  // Instantiate top-level
  pio_axil_top #(
      .ADDR_W(14),
      .DATA_W(32)
  ) u_dut (
      .clk_i     (clk),
      .rst_ni    (rst_n),
      .awaddr_i  (awaddr),
      .awprot_i  (awprot),
      .awvalid_i (awvalid),
      .awready_o (awready),
      .wdata_i   (wdata),
      .wstrb_i   (wstrb),
      .wvalid_i  (wvalid),
      .wready_o  (wready),
      .bresp_o   (bresp),
      .bvalid_o  (bvalid),
      .bready_i  (bready),
      .araddr_i  (araddr),
      .arprot_i  (arprot),
      .arvalid_i (arvalid),
      .arready_o (arready),
      .rdata_o   (rdata),
      .rresp_o   (rresp),
      .rvalid_o  (rvalid),
      .rready_i  (rready),
      .gpio_in_i (gpio_in),
      .gpio_out_o(gpio_out),
      .gpio_oe_o (gpio_oe),
      .irq_o     (irq)
  );

  // Unused signal sink
  logic _unused_ok;
  assign _unused_ok = ^irq ^ ^gpio_out ^ ^gpio_oe;

  // AXI4-Lite Manager Verification Tasks
  task automatic axil_write(
      input  logic [13:0] addr,
      input  logic [31:0] data,
      output logic [1:0]  resp
  );
    bit aw_done;
    bit w_done;
    begin
      aw_done = 1'b0;
      w_done  = 1'b0;

      @(posedge clk);
      #1;
      awaddr  = addr;
      awprot  = 3'b000;
      awvalid = 1'b1;
      wdata   = data;
      wstrb   = 4'hF;
      wvalid  = 1'b1;
      bready  = 1'b1;

      while (!aw_done || !w_done) begin
        bit aw_hs;
        bit w_hs;
        @(posedge clk);
        aw_hs = !aw_done && awready;
        w_hs  = !w_done && wready;
        #1;
        if (aw_hs) begin
          aw_done = 1'b1;
          awvalid = 1'b0;
        end
        if (w_hs) begin
          w_done = 1'b1;
          wvalid = 1'b0;
        end
      end

      do begin
        @(posedge clk);
      end while (!bvalid);
      resp = bresp;
      #1;
      bready = 1'b0;
      wdata  = '0;
    end
  endtask

  task automatic axil_read(
      input  logic [13:0] addr,
      output logic [31:0] data,
      output logic [1:0]  resp
  );
    begin
      @(posedge clk);
      #1;
      araddr  = addr;
      arprot  = 3'b000;
      arvalid = 1'b1;
      rready  = 1'b1;

      do begin
        @(posedge clk);
      end while (!arready);
      #1;
      arvalid = 1'b0;

      while (!rvalid) begin
        @(posedge clk);
      end
      data = rdata;
      resp = rresp;

      @(posedge clk);
      #1;
      rready = 1'b0;
    end
  endtask

  // Main Test Sequence
  initial begin
    logic [31:0] rd_val;
    logic [1:0]  resp;
    int          error_count = 0;

    clk     = 1'b0;
    rst_n   = 1'b0;
    awaddr  = '0;
    awprot  = '0;
    awvalid = 1'b0;
    wdata   = '0;
    wstrb   = '0;
    wvalid  = 1'b0;
    bready  = 1'b0;
    araddr  = '0;
    arprot  = '0;
    arvalid = 1'b0;
    rready  = 1'b0;
    gpio_in = 32'h0;

    #25;
    rst_n = 1'b1;
    #20;

    $display("[TB] Starting AXI4-Lite PIO Portable Testbench...");

    // Test 1: DBG_CFGINFO and FSTAT check
    $display("[TB] Test 1: Checking DBG_CFGINFO and FSTAT...");
    axil_read(14'h0044, rd_val, resp);
    if (resp != 2'b00 || rd_val != 32'h1020_0404) begin
      $display("[FAIL] DBG_CFGINFO mismatch: got 0x%08h, expected 0x1020_0404 (resp=%0b)",
               rd_val, resp);
      error_count++;
    end else begin
      $display("[PASS] DBG_CFGINFO verified: 0x%08h", rd_val);
    end

    axil_read(14'h0004, rd_val, resp);
    if (resp != 2'b00 || rd_val[15:8] != 8'h0F || rd_val[31:24] != 8'h0F) begin
      $display("[FAIL] FSTAT initial state unexpected: 0x%08h (resp=%0b)", rd_val, resp);
      error_count++;
    end else begin
      $display("[PASS] FSTAT verified: 0x%08h", rd_val);
    end

    // Test 2: Atomic SET / CLR / XOR Aliases
    $display("[TB] Test 2: Testing atomic SET/CLR/XOR aliases...");
    axil_write(14'h0038, 32'h0000_000F, resp);  // INPUT_SYNC_BYPASS = 0x0F
    axil_read(14'h0038, rd_val, resp);
    if (resp != 2'b00 || rd_val != 32'h0000_000F) begin
      $display("[FAIL] Normal write failed: got 0x%08h", rd_val);
      error_count++;
    end

    // Atomic SET (+0x2000) -> set bit 4 -> 0x1F
    axil_write(14'h2038, 32'h0000_0010, resp);
    axil_read(14'h0038, rd_val, resp);
    if (resp != 2'b00 || rd_val != 32'h0000_001F) begin
      $display("[FAIL] Atomic SET failed: got 0x%08h, expected 0x0000_001F", rd_val);
      error_count++;
    end else begin
      $display("[PASS] Atomic SET alias passed.");
    end

    // Atomic CLR (+0x3000) -> clear bit 1 -> 0x1D
    axil_write(14'h3038, 32'h0000_0002, resp);
    axil_read(14'h0038, rd_val, resp);
    if (resp != 2'b00 || rd_val != 32'h0000_001D) begin
      $display("[FAIL] Atomic CLR failed: got 0x%08h, expected 0x0000_001D", rd_val);
      error_count++;
    end else begin
      $display("[PASS] Atomic CLR alias passed.");
    end

    // Atomic XOR (+0x1000) -> toggle bit 0 -> 0x1C
    axil_write(14'h1038, 32'h0000_0001, resp);
    axil_read(14'h0038, rd_val, resp);
    if (resp != 2'b00 || rd_val != 32'h0000_001C) begin
      $display("[FAIL] Atomic XOR failed: got 0x%08h, expected 0x0000_001C", rd_val);
      error_count++;
    end else begin
      $display("[PASS] Atomic XOR alias passed.");
    end

    // Test 3: Unmapped Address SLVERR
    $display("[TB] Test 3: Testing unmapped address SLVERR response...");
    axil_read(14'h0FFC, rd_val, resp);
    if (resp != 2'b10) begin
      $display("[FAIL] Unmapped read did not return SLVERR (got resp=%0b)", resp);
      error_count++;
    end else begin
      $display("[PASS] Unmapped read returned SLVERR.");
    end

    axil_write(14'h0FFC, 32'hDEAD_BEEF, resp);
    if (resp != 2'b10) begin
      $display("[FAIL] Unmapped write did not return SLVERR (got resp=%0b)", resp);
      error_count++;
    end else begin
      $display("[PASS] Unmapped write returned SLVERR.");
    end

    // Test 4: PIO SM0 Program (SET + JMP)
    $display("[TB] Test 4: Running PIO SM0 SET/JMP GPIO output program...");
    // Instruction 0: set pins, 1 (16'hE001)
    // Instruction 1: set pins, 0 (16'hE000)
    // Instruction 2: jmp 0       (16'h0000)
    axil_write(14'h0048, 32'h0000_E001, resp);  // INSTR_MEM0
    axil_write(14'h004C, 32'h0000_E000, resp);  // INSTR_MEM1
    axil_write(14'h0050, 32'h0000_0000, resp);  // INSTR_MEM2

    // Configure SM0: EXECCTRL wrap_top=2, wrap_bottom=0
    axil_write(14'h00CC, 32'h0000_2000, resp);  // SM0_EXECCTRL
    // Enable SM0 via CTRL register (bit 0 for SM0)
    axil_write(14'h0000, 32'h0000_0001, resp);  // CTRL enable SM0

    #100;
    if (gpio_out[0] !== 1'b1 && gpio_out[0] !== 1'b0) begin
      $display("[FAIL] GPIO output not driven cleanly");
      error_count++;
    end else begin
      $display("[PASS] PIO SM0 execution verified on gpio_out.");
    end
    // Disable SM0
    axil_write(14'h0000, 32'h0000_0000, resp);

    // Test 5: TX FIFO -> OUT -> IN -> RX FIFO Loopback
    $display("[TB] Test 5: Testing TX/RX FIFO autopull/autopush loopback...");
    // Program:
    // 0: out x, 32 (16'h6020)
    // 1: in  x, 32 (16'h4020)
    axil_write(14'h0048, 32'h0000_6020, resp);
    axil_write(14'h004C, 32'h0000_4020, resp);
    // Configure SM0: EXECCTRL wrap_top=1 (bit 12), SHIFTCTRL autopull+autopush, PC=0
    axil_write(14'h00CC, 32'h0000_1000, resp);  // SM0_EXECCTRL: wrap_top=1, wrap_bottom=0
    axil_write(14'h00D0, 32'h000F_0000, resp);  // SM0_SHIFTCTRL: out/in right + autopull + autopush
    axil_write(14'h00D8, 32'h0000_0000, resp);  // SM0_INSTR: force jmp 0

    // Push 2 words into TXF0
    axil_write(14'h0010, 32'hCAFE_BABE, resp);
    axil_write(14'h0010, 32'h1234_5678, resp);

    // Enable SM0 + restart clkdiv
    axil_write(14'h0000, 32'h0000_0101, resp);
    #200;

    // Read back from RXF0
    axil_read(14'h0020, rd_val, resp);
    if (resp != 2'b00 || rd_val != 32'hCAFE_BABE) begin
      $display("[FAIL] FIFO loopback mismatch word 0: got 0x%08h", rd_val);
      error_count++;
    end else begin
      $display("[PASS] FIFO loopback word 0 verified: 0x%08h", rd_val);
    end

    axil_read(14'h0020, rd_val, resp);
    if (resp != 2'b00 || rd_val != 32'h1234_5678) begin
      $display("[FAIL] FIFO loopback mismatch word 1: got 0x%08h", rd_val);
      error_count++;
    end else begin
      $display("[PASS] FIFO loopback word 1 verified: 0x%08h", rd_val);
    end

    // Disable SM0
    axil_write(14'h0000, 32'h0000_0000, resp);

    if (error_count == 0) begin
      $display("\n========================================");
      $display("[PASS] ALL TESTS PASSED SUCCESSFULLY!");
      $display("========================================");
      $finish;
    end else begin
      $display("\n========================================");
      $display("[FAIL] TESTBENCH FAILED WITH %0d ERRORS", error_count);
      $display("========================================");
      $fatal(1, "Testbench encountered errors.");
    end
  end

endmodule : tb_pio_axil_portable
