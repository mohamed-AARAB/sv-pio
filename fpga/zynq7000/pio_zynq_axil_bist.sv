// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Copyright (c) 2026 Mohamed AARAB
//
/// @file pio_zynq_axil_bist.sv
/// @brief Synthesizable on-chip Hardware BIST for pio_axil_top on Xilinx Zynq-7000.
/// @details Runs an autonomous 2-phase AMBA 4 AXI4-Lite master FSM directly in
///          FPGA fabric (no CPU or JTAG required):
///            Phase 1 (Self-Test):
///              1. Reads DBG_CFGINFO (0x044) and verifies 32'h1020_0404.
///              2. Tests atomic aliases (SET/CLR/XOR) on INPUT_SYNC_BYPASS (0x038).
///              3. Loads SM0 loopback program (`pull block`, `out x, 32`,
///                 `mov isr, x`, `push block`), pushes 32'hA55A_1234 into TXF0,
///                 polls FLEVEL until RX0 is non-empty, reads RXF0, and verifies
///                 32'hA55A_1234.
///            Phase 2 (PIO Heartbeat):
///              Configures SM0 with a 2-instruction toggle program
///              (`set pins, 1 [31]` / `set pins, 0 [31]`) so `led_pio_o`
///              (GPIO0) blinks autonomously.

module pio_zynq_axil_bist #(
    /// Input clock frequency in Hz (used for hardware timing documentation).
    parameter int unsigned CLK_HZ   = 100_000_000,
    /// 1 = fast clock divider for simulation; 0 = visible slow toggle in hardware.
    parameter bit          SIM_FAST = 1'b0
) (
    input  logic       clk_i,
    input  logic       rst_ni,
    output logic       led_pass_o,
    output logic       led_fail_o,
    output logic       led_done_o,
    output logic       led_pio_o,
    output logic [3:0] pio_gpio_o
);

  // Synchronized active-low reset
  logic rst_n;
  prim_rst_sync #(
      .STAGES(2)
  ) u_rst_sync (
      .clk_i      (clk_i),
      .rst_ni     (rst_ni),
      .scan_mode_i(1'b0),
      .rst_no     (rst_n)
  );

  // AXI4-Lite Master -> pio_axil_top signals
  logic [13:0] awaddr_q;
  logic [2:0]  awprot_q;
  logic        awvalid_q;
  logic        awready;

  logic [31:0] wdata_q;
  logic [3:0]  wstrb_q;
  logic        wvalid_q;
  logic        wready;

  logic [1:0]  bresp;
  logic        bvalid;
  logic        bready_q;

  logic [13:0] araddr_q;
  logic [2:0]  arprot_q;
  logic        arvalid_q;
  logic        arready;

  logic [31:0] rdata;
  logic [1:0]  rresp;
  logic        rvalid;
  logic        rready_q;

  // PIO GPIOs & IRQs
  logic [31:0] gpio_out;
  logic [31:0] gpio_oe;
  logic [1:0]  irq;

  pio_axil_top #(
      .ADDR_W(14),
      .DATA_W(32)
  ) u_pio_top (
      .clk_i     (clk_i),
      .rst_ni    (rst_n),
      .awaddr_i  (awaddr_q),
      .awprot_i  (awprot_q),
      .awvalid_i (awvalid_q),
      .awready_o (awready),
      .wdata_i   (wdata_q),
      .wstrb_i   (wstrb_q),
      .wvalid_i  (wvalid_q),
      .wready_o  (wready),
      .bresp_o   (bresp),
      .bvalid_o  (bvalid),
      .bready_i  (bready_q),
      .araddr_i  (araddr_q),
      .arprot_i  (arprot_q),
      .arvalid_i (arvalid_q),
      .arready_o (arready),
      .rdata_o   (rdata),
      .rresp_o   (rresp),
      .rvalid_o  (rvalid),
      .rready_i  (rready_q),
      .gpio_in_i (32'd0),
      .gpio_out_o(gpio_out),
      .gpio_oe_o (gpio_oe),
      .irq_o     (irq)
  );

  // ---------------------------------------------------------------------------
  // BIST Sequencer FSM (AMBA 4 AXI4-Lite Master)
  // ---------------------------------------------------------------------------
  localparam logic [31:0] EXPECTED_CFGINFO = 32'h1020_0404;
  localparam logic [31:0] EXPECTED_ALIAS   = 32'h0000_F0FF;
  localparam logic [31:0] TEST_PATTERN     = 32'hA55A_1234;
  localparam logic [31:0] HB_CLKDIV        = SIM_FAST ? 32'h0001_0000 :
                                             ((CLK_HZ > 0) ? 32'hFFFF_0000 : 32'hFFFF_0000);

  typedef enum logic [2:0] {
    PHASE_CMD  = 3'd0,
    PHASE_WR   = 3'd1,
    PHASE_RD   = 3'd2,
    PHASE_PASS = 3'd3,
    PHASE_FAIL = 3'd4
  } phase_e;

  // Command step indices
  localparam int unsigned STEP_RD_CFGINFO  = 0;
  localparam int unsigned STEP_ALIAS_WR    = 1;
  localparam int unsigned STEP_ALIAS_SET   = 2;
  localparam int unsigned STEP_ALIAS_CLR   = 3;
  localparam int unsigned STEP_ALIAS_XOR   = 4;
  localparam int unsigned STEP_ALIAS_RD    = 5;
  localparam int unsigned STEP_IMEM0_LP    = 6;
  localparam int unsigned STEP_IMEM1_LP    = 7;
  localparam int unsigned STEP_IMEM2_LP    = 8;
  localparam int unsigned STEP_IMEM3_LP    = 9;
  localparam int unsigned STEP_EXEC_LP     = 10;
  localparam int unsigned STEP_SHIFT_LP    = 11;
  localparam int unsigned STEP_CLKDIV_LP   = 12;
  localparam int unsigned STEP_TXF0_PUSH   = 13;
  localparam int unsigned STEP_CTRL_EN_LP  = 14;
  localparam int unsigned STEP_POLL_FLEVEL = 15;
  localparam int unsigned STEP_RD_RXF0     = 16;
  localparam int unsigned STEP_CTRL_DIS    = 17;
  localparam int unsigned STEP_IMEM0_HB    = 18;
  localparam int unsigned STEP_IMEM1_HB    = 19;
  localparam int unsigned STEP_EXEC_HB     = 20;
  localparam int unsigned STEP_PINCTRL_HB  = 21;
  localparam int unsigned STEP_CLKDIV_HB   = 22;
  localparam int unsigned STEP_JMP0_HB     = 23;
  localparam int unsigned STEP_CTRL_EN_HB  = 24;

`ifdef TARGET_FPGA
  (* mark_debug = "true" *)
`endif
  phase_e      phase_q;
`ifdef TARGET_FPGA
  (* mark_debug = "true" *)
`endif
  logic [4:0]  step_q;
`ifdef TARGET_FPGA
  (* mark_debug = "true" *)
`endif
  logic [31:0] rdata_q;
  logic        aw_done_q;
  logic        w_done_q;
  logic        ar_done_q;

  logic        cmd_is_wr;
  logic        cmd_is_poll;
  logic        cmd_check_eq;
  logic [13:0] cmd_addr;
  logic [31:0] cmd_wdata;
  logic [31:0] cmd_expect;
  logic [31:0] cmd_mask;

  // Command ROM for the 2-phase BIST sequence
  always_comb begin : p_bist_rom
    cmd_is_wr    = 1'b1;
    cmd_is_poll  = 1'b0;
    cmd_check_eq = 1'b0;
    cmd_addr     = 14'h0000;
    cmd_wdata    = 32'h0000_0000;
    cmd_expect   = 32'h0000_0000;
    cmd_mask     = 32'h0000_0000;

    unique case (int'(step_q))
      // Phase 1.1: Verify DBG_CFGINFO
      STEP_RD_CFGINFO: begin
        cmd_is_wr    = 1'b0;
        cmd_check_eq = 1'b1;
        cmd_addr     = 14'h0044;  // DBG_CFGINFO
        cmd_expect   = EXPECTED_CFGINFO;
      end

      // Phase 1.2: Atomic alias test on INPUT_SYNC_BYPASS (0x038)
      STEP_ALIAS_WR: begin
        cmd_addr  = 14'h0038;     // Normal write
        cmd_wdata = 32'h0000_00F0;
      end
      STEP_ALIAS_SET: begin
        cmd_addr  = 14'h2038;     // SET alias (+0x2000) -> 0x0000_0FFF
        cmd_wdata = 32'h0000_0F0F;
      end
      STEP_ALIAS_CLR: begin
        cmd_addr  = 14'h3038;     // CLR alias (+0x3000) -> 0x0000_0F00
        cmd_wdata = 32'h0000_00FF;
      end
      STEP_ALIAS_XOR: begin
        cmd_addr  = 14'h1038;     // XOR alias (+0x1000) -> 0x0000_F0FF
        cmd_wdata = 32'h0000_FFFF;
      end
      STEP_ALIAS_RD: begin
        cmd_is_wr    = 1'b0;
        cmd_check_eq = 1'b1;
        cmd_addr     = 14'h0038;  // Read back INPUT_SYNC_BYPASS
        cmd_expect   = EXPECTED_ALIAS;
      end

      // Phase 1.3: SM0 loopback program (pull block / out x, 32 / mov isr, x / push block)
      STEP_IMEM0_LP: begin
        cmd_addr  = 14'h0048;     // INSTR_MEM0: pull block
        cmd_wdata = 32'h0000_80A0;
      end
      STEP_IMEM1_LP: begin
        cmd_addr  = 14'h004C;     // INSTR_MEM1: out x, 32
        cmd_wdata = 32'h0000_6020;
      end
      STEP_IMEM2_LP: begin
        cmd_addr  = 14'h0050;     // INSTR_MEM2: mov isr, x
        cmd_wdata = 32'h0000_A0C1;
      end
      STEP_IMEM3_LP: begin
        cmd_addr  = 14'h0054;     // INSTR_MEM3: push block
        cmd_wdata = 32'h0000_8020;
      end
      STEP_EXEC_LP: begin
        cmd_addr  = 14'h00CC;     // SM0_EXECCTRL: wrap_top=3, wrap_bottom=0
        cmd_wdata = 32'h0000_3000;
      end
      STEP_SHIFT_LP: begin
        cmd_addr  = 14'h00D0;     // SM0_SHIFTCTRL: out_shiftdir=1, in_shiftdir=1
        cmd_wdata = 32'h000C_0000;
      end
      STEP_CLKDIV_LP: begin
        cmd_addr  = 14'h00C8;     // SM0_CLKDIV: 1.0
        cmd_wdata = 32'h0001_0000;
      end
      STEP_TXF0_PUSH: begin
        cmd_addr  = 14'h0010;     // TXF0
        cmd_wdata = TEST_PATTERN;
      end
      STEP_CTRL_EN_LP: begin
        cmd_addr  = 14'h0000;     // CTRL: CLKDIV_RESTART0 | SM_ENABLE0
        cmd_wdata = 32'h0000_0101;
      end
      STEP_POLL_FLEVEL: begin
        cmd_is_wr   = 1'b0;
        cmd_is_poll = 1'b1;
        cmd_addr    = 14'h000C;   // FLEVEL: RX0 level in bits [7:4]
        cmd_mask    = 32'h0000_00F0;
      end
      STEP_RD_RXF0: begin
        cmd_is_wr    = 1'b0;
        cmd_check_eq = 1'b1;
        cmd_addr     = 14'h0020;  // RXF0
        cmd_expect   = TEST_PATTERN;
      end

      // Phase 2: PIO Heartbeat on GPIO0 (led_pio_o)
      STEP_CTRL_DIS: begin
        cmd_addr  = 14'h0000;     // CTRL: disable SM0
        cmd_wdata = 32'h0000_0000;
      end
      STEP_IMEM0_HB: begin
        cmd_addr  = 14'h0048;     // INSTR_MEM0: set pins, 1 [31]
        cmd_wdata = 32'h0000_FF01;
      end
      STEP_IMEM1_HB: begin
        cmd_addr  = 14'h004C;     // INSTR_MEM1: set pins, 0 [31]
        cmd_wdata = 32'h0000_FF00;
      end
      STEP_EXEC_HB: begin
        cmd_addr  = 14'h00CC;     // SM0_EXECCTRL: wrap_top=1, wrap_bottom=0
        cmd_wdata = 32'h0000_1000;
      end
      STEP_PINCTRL_HB: begin
        cmd_addr  = 14'h00DC;     // SM0_PINCTRL: set_count=4, set_base=0
        cmd_wdata = 32'h1000_0000;
      end
      STEP_CLKDIV_HB: begin
        cmd_addr  = 14'h00C8;     // SM0_CLKDIV: heartbeat rate
        cmd_wdata = HB_CLKDIV;
      end
      STEP_JMP0_HB: begin
        cmd_addr  = 14'h00D8;     // SM0_INSTR: force jmp 0
        cmd_wdata = 32'h0000_0000;
      end
      STEP_CTRL_EN_HB: begin
        cmd_addr  = 14'h0000;     // CTRL: CLKDIV_RESTART0 | SM_ENABLE0
        cmd_wdata = 32'h0000_0101;
      end
      default: begin
        cmd_is_wr = 1'b0;
      end
    endcase
  end

  always_ff @(posedge clk_i or negedge rst_n) begin : p_bist_fsm
    if (!rst_n) begin
      phase_q    <= PHASE_CMD;
      step_q     <= 5'd0;
      rdata_q    <= 32'd0;
      aw_done_q  <= 1'b0;
      w_done_q   <= 1'b0;
      ar_done_q  <= 1'b0;
      awaddr_q   <= 14'd0;
      awprot_q   <= 3'b000;
      awvalid_q  <= 1'b0;
      wdata_q    <= 32'd0;
      wstrb_q    <= 4'hF;
      wvalid_q   <= 1'b0;
      bready_q   <= 1'b0;
      araddr_q   <= 14'd0;
      arprot_q   <= 3'b000;
      arvalid_q  <= 1'b0;
      rready_q   <= 1'b0;
      led_pass_o <= 1'b0;
      led_fail_o <= 1'b0;
      led_done_o <= 1'b0;
    end else begin
      unique case (phase_q)
        PHASE_CMD: begin
          if (cmd_is_wr) begin
            awaddr_q  <= cmd_addr;
            awprot_q  <= 3'b000;
            awvalid_q <= 1'b1;
            wdata_q   <= cmd_wdata;
            wstrb_q   <= 4'hF;
            wvalid_q  <= 1'b1;
            bready_q  <= 1'b1;
            aw_done_q <= 1'b0;
            w_done_q  <= 1'b0;
            phase_q   <= PHASE_WR;
          end else begin
            araddr_q  <= cmd_addr;
            arprot_q  <= 3'b000;
            arvalid_q <= 1'b1;
            rready_q  <= 1'b1;
            ar_done_q <= 1'b0;
            phase_q   <= PHASE_RD;
          end
        end

        PHASE_WR: begin
          if (awvalid_q && awready) begin
            awvalid_q <= 1'b0;
            aw_done_q <= 1'b1;
          end
          if (wvalid_q && wready) begin
            wvalid_q <= 1'b0;
            w_done_q <= 1'b1;
          end

          if ((aw_done_q || (awvalid_q && awready)) &&
              (w_done_q  || (wvalid_q  && wready))  &&
              bvalid) begin
            bready_q <= 1'b0;
            if (bresp != 2'b00) begin
              phase_q    <= PHASE_FAIL;
              led_done_o <= 1'b1;
              led_fail_o <= 1'b1;
            end else if ({27'd0, step_q} == STEP_CTRL_EN_HB) begin
              phase_q    <= PHASE_PASS;
              led_done_o <= 1'b1;
              led_pass_o <= 1'b1;
            end else begin
              step_q  <= step_q + 5'd1;
              phase_q <= PHASE_CMD;
            end
          end
        end

        PHASE_RD: begin
          if (arvalid_q && arready) begin
            arvalid_q <= 1'b0;
            ar_done_q <= 1'b1;
          end

          if ((ar_done_q || (arvalid_q && arready)) && rvalid) begin
            rready_q <= 1'b0;
            rdata_q  <= rdata;
            if (rresp != 2'b00) begin
              phase_q    <= PHASE_FAIL;
              led_done_o <= 1'b1;
              led_fail_o <= 1'b1;
            end else if (cmd_is_poll) begin
              if ((rdata & cmd_mask) != 32'd0) begin
                step_q  <= step_q + 5'd1;
                phase_q <= PHASE_CMD;
              end else begin
                phase_q <= PHASE_CMD;
              end
            end else if (cmd_check_eq && (rdata != cmd_expect)) begin
              phase_q    <= PHASE_FAIL;
              led_done_o <= 1'b1;
              led_fail_o <= 1'b1;
            end else begin
              step_q  <= step_q + 5'd1;
              phase_q <= PHASE_CMD;
            end
          end
        end

        PHASE_PASS: begin
          led_done_o <= 1'b1;
          led_pass_o <= 1'b1;
        end

        PHASE_FAIL: begin
          led_done_o <= 1'b1;
          led_fail_o <= 1'b1;
        end

        default: phase_q <= PHASE_FAIL;
      endcase
    end
  end

  // PIO-generated heartbeat & GPIO outputs
  assign led_pio_o  = gpio_out[0];
  assign pio_gpio_o = gpio_out[3:0];

  // Cleanly sink unused diagnostic/upper signals for strict lint
  logic _unused_ok;
  assign _unused_ok = &{1'b0, irq, gpio_oe, gpio_out[31:4], rdata_q};

endmodule : pio_zynq_axil_bist
