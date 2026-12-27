// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Copyright (c) Mohamed AARAB
//
/// @file ahb5_pio_zynq_bist.sv
/// @brief Synthesizable on-chip Hardware BIST for ahb5_pio on Xilinx Zynq-7010.
/// @details Runs an autonomous 2-phase AHB5 master FSM directly in FPGA fabric
///          (no CPU or JTAG required):
///            1. Reads DBG_CFGINFO (0x044) and verifies 32'h1020_0404 (RP2350 v1).
///            2. Loads a 2-instruction TX->RX autopull/autopush loopback program
///               (`out x, 32` / `in x, 32`), pushes 32'hA55A_1234 into TXF0,
///               runs SM0, reads RXF0, and verifies 32'hA55A_1234.
///            3. On PASS, reconfigures SM0 to drive a continuous PIO-generated
///               square-wave heartbeat on `pio_heartbeat_o` (GPIO0) and `pio_pmod_o`.

module ahb5_pio_zynq_bist #(
    /// 1 = fast clock divider for simulation; 0 = visible slow toggle at 100 MHz.
    parameter bit SIM_FAST = 1'b0
) (
    input  logic       clk_i,
    input  logic       rst_ni,
    output logic       bist_done_o,
    output logic       bist_pass_o,
    output logic       bist_fail_o,
    output logic       pio_heartbeat_o,
    output logic [3:0] pio_pmod_o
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

  // AHB5 signals (2-phase pipelined master -> ahb5_pio_top)
  logic        hsel_q;
  logic [1:0]  htrans_q;
  logic        hwrite_q;
  logic [13:0] haddr_q;
  logic [31:0] hwdata_q;
  logic [31:0] hrdata;
  logic        hreadyout;
  logic        hresp;

  // PIO GPIOs & IRQs
  logic [31:0] gpio_out;
  logic [31:0] gpio_oe;
  logic [1:0]  irq;

  ahb5_pio_top #(
      .ADDR_W(14),
      .DATA_W(32)
  ) u_pio_top (
      .clk_i      (clk_i),
      .rst_ni     (rst_n),
      .hsel_i     (hsel_q),
      .htrans_i   (htrans_q),
      .hready_i   (1'b1),
      .hwrite_i   (hwrite_q),
      .hsize_i    (3'b010),
      .hburst_i   (3'b000),
      .hprot_i    (4'b0011),
      .haddr_i    (haddr_q),
      .hwdata_i   (hwdata_q),
      .hrdata_o   (hrdata),
      .hreadyout_o(hreadyout),
      .hresp_o    (hresp),
      .gpio_in_i  (32'd0),
      .gpio_out_o (gpio_out),
      .gpio_oe_o  (gpio_oe),
      .irq_o      (irq)
  );

  // ---------------------------------------------------------------------------
  // BIST Sequencer FSM (clean 2-phase AHB5 address -> data handshake)
  // ---------------------------------------------------------------------------
  localparam logic [31:0] EXPECTED_CFGINFO = 32'h1020_0404;
  localparam logic [31:0] TEST_PATTERN     = 32'hA55A_1234;
  localparam logic [31:0] HB_CLKDIV        = SIM_FAST ? 32'h0004_0000 : 32'hFFFF_0000;

  typedef enum logic [2:0] {
    PHASE_CMD   = 3'd0,
    PHASE_ADDR  = 3'd1,
    PHASE_DATA  = 3'd2,
    PHASE_WAIT  = 3'd3,
    PHASE_PASS  = 3'd4,
    PHASE_FAIL  = 3'd5
  } phase_e;

  // Command step indices
  localparam int unsigned STEP_RD_CFGINFO  = 0;
  localparam int unsigned STEP_IMEM0_LP    = 1;
  localparam int unsigned STEP_IMEM1_LP    = 2;
  localparam int unsigned STEP_EXEC_LP     = 3;
  localparam int unsigned STEP_SHIFT_LP    = 4;
  localparam int unsigned STEP_CLKDIV_LP   = 5;
  localparam int unsigned STEP_TXF0_PUSH   = 6;
  localparam int unsigned STEP_CTRL_EN_LP  = 7;
  localparam int unsigned STEP_WAIT_LP     = 8;
  localparam int unsigned STEP_RD_RXF0     = 9;
  localparam int unsigned STEP_CTRL_DIS    = 10;
  localparam int unsigned STEP_IMEM0_HB    = 11;
  localparam int unsigned STEP_IMEM1_HB    = 12;
  localparam int unsigned STEP_PINCTRL_HB  = 13;
  localparam int unsigned STEP_CLKDIV_HB   = 14;
  localparam int unsigned STEP_JMP0_HB     = 15;
  localparam int unsigned STEP_CTRL_EN_HB  = 16;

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
  logic [5:0]  wait_cnt_q;
  logic        cmd_is_wr;
  logic        cmd_is_wait;
  logic        cmd_check_eq;
  logic [13:0] cmd_addr;
  logic [31:0] cmd_wdata;
  logic [31:0] cmd_expect;

  // Command ROM for the BIST sequence
  always_comb begin : p_bist_rom
    cmd_is_wr    = 1'b1;
    cmd_is_wait  = 1'b0;
    cmd_check_eq = 1'b0;
    cmd_addr     = 14'h0000;
    cmd_wdata    = 32'h0000_0000;
    cmd_expect   = 32'h0000_0000;

    unique case (int'(step_q))
      STEP_RD_CFGINFO: begin
        cmd_is_wr    = 1'b0;
        cmd_check_eq = 1'b1;
        cmd_addr     = 14'h0044;  // DBG_CFGINFO
        cmd_expect   = EXPECTED_CFGINFO;
      end
      STEP_IMEM0_LP: begin
        cmd_addr  = 14'h0048;     // INSTR_MEM0: out x, 32
        cmd_wdata = 32'h0000_6020;
      end
      STEP_IMEM1_LP: begin
        cmd_addr  = 14'h004C;     // INSTR_MEM1: in x, 32
        cmd_wdata = 32'h0000_4020;
      end
      STEP_EXEC_LP: begin
        cmd_addr  = 14'h00CC;     // SM0_EXECCTRL: wrap_top=1, wrap_bottom=0
        cmd_wdata = 32'h0000_1000;
      end
      STEP_SHIFT_LP: begin
        cmd_addr  = 14'h00D0;     // SM0_SHIFTCTRL: out/in right + autopull + autopush
        cmd_wdata = 32'h000F_0000;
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
      STEP_WAIT_LP: begin
        cmd_is_wait = 1'b1;
      end
      STEP_RD_RXF0: begin
        cmd_is_wr    = 1'b0;
        cmd_check_eq = 1'b1;
        cmd_addr     = 14'h0020;  // RXF0
        cmd_expect   = TEST_PATTERN;
      end
      STEP_CTRL_DIS: begin
        cmd_addr  = 14'h0000;     // CTRL: disable SM0
        cmd_wdata = 32'h0000_0000;
      end
      STEP_IMEM0_HB: begin
        cmd_addr  = 14'h0048;     // INSTR_MEM0: set pins, 15 (GPIO[3:0] high)
        cmd_wdata = 32'h0000_E00F;
      end
      STEP_IMEM1_HB: begin
        cmd_addr  = 14'h004C;     // INSTR_MEM1: set pins, 0 (GPIO[3:0] low)
        cmd_wdata = 32'h0000_E000;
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
        cmd_is_wait = 1'b1;
      end
    endcase
  end

  always_ff @(posedge clk_i or negedge rst_n) begin : p_bist_fsm
    if (!rst_n) begin
      phase_q     <= PHASE_CMD;
      step_q      <= 5'd0;
      rdata_q     <= 32'd0;
      wait_cnt_q  <= 6'd0;
      hsel_q      <= 1'b0;
      htrans_q    <= 2'b00;
      hwrite_q    <= 1'b0;
      haddr_q     <= 14'd0;
      hwdata_q    <= 32'd0;
      bist_done_o <= 1'b0;
      bist_pass_o <= 1'b0;
      bist_fail_o <= 1'b0;
    end else begin
      unique case (phase_q)
        PHASE_CMD: begin
          if (cmd_is_wait) begin
            wait_cnt_q <= 6'd20;
            phase_q    <= PHASE_WAIT;
          end else begin
            // Drive AHB5 Address Phase
            hsel_q   <= 1'b1;
            htrans_q <= 2'b10;  // NONSEQ
            hwrite_q <= cmd_is_wr;
            haddr_q  <= cmd_addr;
            phase_q  <= PHASE_ADDR;
          end
        end

        PHASE_ADDR: begin
          // Transition to Data Phase (return bus to IDLE)
          if (hreadyout) begin
            hsel_q   <= 1'b0;
            htrans_q <= 2'b00;
            hwdata_q <= cmd_wdata;
            phase_q  <= PHASE_DATA;
          end
        end

        PHASE_DATA: begin
          if (hreadyout) begin
            rdata_q <= hrdata;
            if (hresp) begin
              phase_q     <= PHASE_FAIL;
              bist_done_o <= 1'b1;
              bist_fail_o <= 1'b1;
            end else if (cmd_check_eq && (hrdata != cmd_expect)) begin
              phase_q     <= PHASE_FAIL;
              bist_done_o <= 1'b1;
              bist_fail_o <= 1'b1;
            end else if ({27'd0, step_q} == STEP_CTRL_EN_HB) begin
              phase_q     <= PHASE_PASS;
              bist_done_o <= 1'b1;
              bist_pass_o <= 1'b1;
            end else begin
              step_q  <= step_q + 5'd1;
              phase_q <= PHASE_CMD;
            end
          end
        end

        PHASE_WAIT: begin
          if (wait_cnt_q == 6'd0) begin
            step_q  <= step_q + 5'd1;
            phase_q <= PHASE_CMD;
          end else begin
            wait_cnt_q <= wait_cnt_q - 6'd1;
          end
        end

        PHASE_PASS: begin
          bist_done_o <= 1'b1;
          bist_pass_o <= 1'b1;
        end

        PHASE_FAIL: begin
          bist_done_o <= 1'b1;
          bist_fail_o <= 1'b1;
        end

        default: phase_q <= PHASE_FAIL;
      endcase
    end
  end

  // PIO-generated heartbeat & PMOD outputs
  assign pio_heartbeat_o = gpio_out[0];
  assign pio_pmod_o      = gpio_out[3:0];

  // Cleanly sink unused diagnostic/upper signals for strict lint
  logic _unused_ok;
  assign _unused_ok = &{1'b0, irq, gpio_oe, gpio_out[31:4], rdata_q};

endmodule : ahb5_pio_zynq_bist
