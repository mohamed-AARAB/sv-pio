// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Copyright (c) Mohamed AARAB
//
/// @file pio_core.sv
/// @brief Protocol-agnostic RP2350-compatible PIO block core (4 SMs, shared IMEM, IRQs, GPIOs).
/// @details Connects the PeakRDL-generated CSR hardware interface (`hwif_in` /
///          `hwif_out`) to the 4 state machines, 4 dual FIFOs, 4 fractional
///          clock dividers, shared 32x16 instruction memory, 8 IRQ flags,
///          2 system interrupt outputs, and 32 synchronized GPIO I/Os.
///
///          Completely decoupled from any bus wrapper so AHB5 / AXI4-Lite /
///          APB / Wishbone wrappers reuse this core untouched via `pio_subsys`.

module pio_core
  import pio_pkg::*;
  import pio_csr_pkg::*;
(
    input  logic                 clk_i,
    input  logic                 rst_ni,

    // PeakRDL CSR hardware interface
    input  pio_regs__out_t       hwif_out_i,
    output pio_regs__in_t        hwif_in_o,

    // GPIO interface (32-pin PIO window)
    input  logic [NUM_GPIO-1:0]  gpio_in_i,
    output logic [NUM_GPIO-1:0]  gpio_out_o,
    output logic [NUM_GPIO-1:0]  gpio_oe_o,

    // System interrupt outputs (IRQ0 and IRQ1)
    output logic [1:0]           irq_o
);

  // ---------------------------------------------------------------------------
  // Internal interconnect
  // ---------------------------------------------------------------------------
  logic [NUM_SM-1:0]       sm_enable;
  logic [NUM_SM-1:0]       sm_restart;
  logic [NUM_SM-1:0]       clkdiv_restart;
  logic [NUM_SM-1:0]       sm_clk_en;
  pio_sm_cfg_t             sm_cfg       [NUM_SM];

  // Instruction memory
  logic                    imem_we;
  logic [4:0]              imem_waddr;
  logic [15:0]             imem_wdata;
  logic [NUM_SM-1:0][4:0]  sm_pc;
  logic [NUM_SM-1:0][15:0] sm_imem_instr;
  logic [NUM_SM-1:0][15:0] sm_cur_instr;

  // Forced instruction execution
  logic [NUM_SM-1:0]       sm_force_we;
  logic [15:0]             sm_force_instr [NUM_SM];
  logic [NUM_SM-1:0]       sm_exec_stalled;

  // FIFOs
  logic [NUM_SM-1:0]       cpu_tx_push;
  logic [31:0]             cpu_tx_wdata   [NUM_SM];
  logic [NUM_SM-1:0]       cpu_rx_pop;
  logic [31:0]             cpu_rx_rdata   [NUM_SM];
  logic [NUM_SM-1:0]       sm_tx_pop;
  logic [31:0]             sm_tx_rdata    [NUM_SM];
  logic [NUM_SM-1:0]       sm_rx_push;
  logic [31:0]             sm_rx_wdata    [NUM_SM];
  logic [NUM_SM-1:0]       sm_rxf_put_en;
  logic [1:0]              sm_rxf_put_idx [NUM_SM];
  logic [31:0]             sm_rxf_put_dat [NUM_SM];
  logic [1:0]              sm_rxf_get_idx [NUM_SM];
  logic [31:0]             sm_rxf_get_dat [NUM_SM];
  logic [NUM_SM-1:0]       cpu_pg_we;
  logic [1:0]              cpu_pg_idx     [NUM_SM];
  logic [31:0]             cpu_pg_wdata   [NUM_SM];
  logic [31:0]             cpu_pg_wbiten  [NUM_SM];
  logic [31:0]             cpu_pg_rdata   [NUM_SM];

  logic [NUM_SM-1:0]       tx_full, tx_empty, rx_full, rx_empty;
  logic [3:0]              tx_level       [NUM_SM];
  logic [3:0]              rx_level       [NUM_SM];
  logic [NUM_SM-1:0]       tx_over, rx_under, tx_stall, rx_stall;

  // FDEBUG sticky flags (per-bit W1C + simultaneous HW event set)
  logic [NUM_SM-1:0]       fdebug_rxstall_q, fdebug_rxunder_q;
  logic [NUM_SM-1:0]       fdebug_txover_q, fdebug_txstall_q;

  // IRQ flags
  logic [NUM_IRQ-1:0]      irq_flags_q, irq_flags_d;
  logic [NUM_IRQ-1:0]      sm_irq_set     [NUM_SM];
  logic [NUM_IRQ-1:0]      sm_irq_clr     [NUM_SM];
  logic [NUM_IRQ-1:0]      sm_prev_set    [NUM_SM];
  logic [NUM_IRQ-1:0]      sm_prev_clr    [NUM_SM];
  logic [NUM_IRQ-1:0]      sm_next_set    [NUM_SM];
  logic [NUM_IRQ-1:0]      sm_next_clr    [NUM_SM];

  // GPIOs
  logic [NUM_GPIO-1:0]     gpio_sync;
  logic [NUM_GPIO-1:0]     gpio_in_eff;
  logic [NUM_GPIO-1:0]     pad_out_q, pad_out_d;
  logic [NUM_GPIO-1:0]     pad_oe_q, pad_oe_d;
  sm_pin_wr_t              sm_pin_wr      [NUM_SM];

  // Tie off unused multi-block / reserved fields cleanly for strict lint.
  logic _unused_ok;
  assign _unused_ok = &{
    1'b0,
    hwif_out_i.CTRL.PREV_PIO_MASK0.value,
    hwif_out_i.CTRL.PREV_PIO_MASK1.value,
    hwif_out_i.CTRL.PREV_PIO_MASK2.value,
    hwif_out_i.CTRL.PREV_PIO_MASK3.value,
    hwif_out_i.CTRL.NEXT_PIO_MASK0.value,
    hwif_out_i.CTRL.NEXT_PIO_MASK1.value,
    hwif_out_i.CTRL.NEXT_PIO_MASK2.value,
    hwif_out_i.CTRL.NEXT_PIO_MASK3.value,
    hwif_out_i.CTRL.NEXTPREV_SM_ENABLE.value,
    hwif_out_i.CTRL.NEXTPREV_SM_DISABLE.value,
    hwif_out_i.CTRL.NEXTPREV_CLKDIV_RESTART.value,
    hwif_out_i.GPIOBASE.GPIOBASE.value,
    hwif_out_i.IRQ.wr_data._reserved_31_8,
    hwif_out_i.IRQ.wr_biten._reserved_31_8,
    hwif_out_i.IRQ_FORCE.wr_data._reserved_31_8,
    hwif_out_i.IRQ_FORCE.wr_biten._reserved_31_8,
    hwif_out_i.FDEBUG.wr_data._reserved_7_4,
    hwif_out_i.FDEBUG.wr_data._reserved_15_12,
    hwif_out_i.FDEBUG.wr_data._reserved_23_20,
    hwif_out_i.FDEBUG.wr_data._reserved_31_28,
    hwif_out_i.FDEBUG.wr_biten._reserved_7_4,
    hwif_out_i.FDEBUG.wr_biten._reserved_15_12,
    hwif_out_i.FDEBUG.wr_biten._reserved_23_20,
    hwif_out_i.FDEBUG.wr_biten._reserved_31_28,
    sm_prev_set[0], sm_prev_set[1], sm_prev_set[2], sm_prev_set[3],
    sm_prev_clr[0], sm_prev_clr[1], sm_prev_clr[2], sm_prev_clr[3],
    sm_next_set[0], sm_next_set[1], sm_next_set[2], sm_next_set[3],
    sm_next_clr[0], sm_next_clr[1], sm_next_clr[2], sm_next_clr[3]
  };

  // ---------------------------------------------------------------------------
  // GPIO 2-FF input synchronizers with per-pin bypass (INPUT_SYNC_BYPASS)
  // ---------------------------------------------------------------------------
  prim_cdc_2ff #(
      .WIDTH (NUM_GPIO),
      .STAGES(2)
  ) u_gpio_sync (
      .clk_i (clk_i),
      .rst_ni(rst_ni),
      .d_i   (gpio_in_i),
      .q_o   (gpio_sync)
  );

  assign gpio_in_eff = (gpio_in_i & hwif_out_i.INPUT_SYNC_BYPASS.INPUT_SYNC_BYPASS.value) |
                       (gpio_sync & ~hwif_out_i.INPUT_SYNC_BYPASS.INPUT_SYNC_BYPASS.value);

  // ---------------------------------------------------------------------------
  // Shared 32 x 16-bit instruction memory
  // ---------------------------------------------------------------------------
  pio_imem #(
      .DEPTH (IMEM_DEPTH),
      .NUM_RD(NUM_SM)
  ) u_imem (
      .clk_i  (clk_i),
      .rst_ni (rst_ni),
      .we_i   (imem_we),
      .waddr_i(imem_waddr),
      .wdata_i(imem_wdata),
      .raddr_i(sm_pc),
      .rdata_o(sm_imem_instr)
  );

  // ---------------------------------------------------------------------------
  // Global control unpacking
  // ---------------------------------------------------------------------------
  assign sm_enable = hwif_out_i.CTRL.SM_ENABLE.value;
  assign sm_restart = {
    hwif_out_i.CTRL.SM_RESTART3.value,
    hwif_out_i.CTRL.SM_RESTART2.value,
    hwif_out_i.CTRL.SM_RESTART1.value,
    hwif_out_i.CTRL.SM_RESTART0.value
  };
  assign clkdiv_restart = {
    hwif_out_i.CTRL.CLKDIV_RESTART3.value,
    hwif_out_i.CTRL.CLKDIV_RESTART2.value,
    hwif_out_i.CTRL.CLKDIV_RESTART1.value,
    hwif_out_i.CTRL.CLKDIV_RESTART0.value
  };

  // ---------------------------------------------------------------------------
  // Generate 4 x (Clock Divider + Dual FIFO + State Machine)
  // ---------------------------------------------------------------------------
  for (genvar s = 0; s < NUM_SM; s++) begin : gen_sm
    // Pack CSR fields into the clean pio_sm_cfg_t struct.
    assign sm_cfg[s].clkdiv.div_int      = hwif_out_i.SM[s].CLKDIV.INT.value;
    assign sm_cfg[s].clkdiv.div_frac     = hwif_out_i.SM[s].CLKDIV.FRAC.value;
    assign sm_cfg[s].exec.side_en        = hwif_out_i.SM[s].EXECCTRL.SIDE_EN.value;
    assign sm_cfg[s].exec.side_pindir    = hwif_out_i.SM[s].EXECCTRL.SIDE_PINDIR.value;
    assign sm_cfg[s].exec.jmp_pin        = hwif_out_i.SM[s].EXECCTRL.JMP_PIN.value;
    assign sm_cfg[s].exec.out_en_sel     = hwif_out_i.SM[s].EXECCTRL.OUT_EN_SEL.value;
    assign sm_cfg[s].exec.inline_out_en  = hwif_out_i.SM[s].EXECCTRL.INLINE_OUT_EN.value;
    assign sm_cfg[s].exec.out_sticky     = hwif_out_i.SM[s].EXECCTRL.OUT_STICKY.value;
    assign sm_cfg[s].exec.wrap_top       = hwif_out_i.SM[s].EXECCTRL.WRAP_TOP.value;
    assign sm_cfg[s].exec.wrap_bottom    = hwif_out_i.SM[s].EXECCTRL.WRAP_BOTTOM.value;
    assign sm_cfg[s].exec.status_sel     =
        status_sel_e'(hwif_out_i.SM[s].EXECCTRL.STATUS_SEL.value);
    assign sm_cfg[s].exec.status_n       = hwif_out_i.SM[s].EXECCTRL.STATUS_N.value;
    assign sm_cfg[s].shift.fjoin_rx      = hwif_out_i.SM[s].SHIFTCTRL.FJOIN_RX.value;
    assign sm_cfg[s].shift.fjoin_tx      = hwif_out_i.SM[s].SHIFTCTRL.FJOIN_TX.value;
    assign sm_cfg[s].shift.pull_thresh   = hwif_out_i.SM[s].SHIFTCTRL.PULL_THRESH.value;
    assign sm_cfg[s].shift.push_thresh   = hwif_out_i.SM[s].SHIFTCTRL.PUSH_THRESH.value;
    assign sm_cfg[s].shift.out_shiftdir  = hwif_out_i.SM[s].SHIFTCTRL.OUT_SHIFTDIR.value;
    assign sm_cfg[s].shift.in_shiftdir   = hwif_out_i.SM[s].SHIFTCTRL.IN_SHIFTDIR.value;
    assign sm_cfg[s].shift.autopull      = hwif_out_i.SM[s].SHIFTCTRL.AUTOPULL.value;
    assign sm_cfg[s].shift.autopush      = hwif_out_i.SM[s].SHIFTCTRL.AUTOPUSH.value;
    assign sm_cfg[s].shift.fjoin_rx_put  = hwif_out_i.SM[s].SHIFTCTRL.FJOIN_RX_PUT.value;
    assign sm_cfg[s].shift.fjoin_rx_get  = hwif_out_i.SM[s].SHIFTCTRL.FJOIN_RX_GET.value;
    assign sm_cfg[s].shift.in_count      = hwif_out_i.SM[s].SHIFTCTRL.IN_COUNT.value;
    assign sm_cfg[s].pin.sideset_count   = hwif_out_i.SM[s].PINCTRL.SIDESET_COUNT.value;
    assign sm_cfg[s].pin.set_count       = hwif_out_i.SM[s].PINCTRL.SET_COUNT.value;
    assign sm_cfg[s].pin.out_count       = hwif_out_i.SM[s].PINCTRL.OUT_COUNT.value;
    assign sm_cfg[s].pin.in_base         = hwif_out_i.SM[s].PINCTRL.IN_BASE.value;
    assign sm_cfg[s].pin.sideset_base    = hwif_out_i.SM[s].PINCTRL.SIDESET_BASE.value;
    assign sm_cfg[s].pin.set_base        = hwif_out_i.SM[s].PINCTRL.SET_BASE.value;
    assign sm_cfg[s].pin.out_base        = hwif_out_i.SM[s].PINCTRL.OUT_BASE.value;

    pio_clkdiv u_clkdiv (
        .clk_i     (clk_i),
        .rst_ni    (rst_ni),
        .restart_i (clkdiv_restart[s]),
        .div_int_i (sm_cfg[s].clkdiv.div_int),
        .div_frac_i(sm_cfg[s].clkdiv.div_frac),
        .clk_en_o  (sm_clk_en[s])
    );

    pio_fifo u_fifo (
        .clk_i            (clk_i),
        .rst_ni           (rst_ni),
        .fjoin_tx_i       (sm_cfg[s].shift.fjoin_tx),
        .fjoin_rx_i       (sm_cfg[s].shift.fjoin_rx),
        .fjoin_rx_put_i   (sm_cfg[s].shift.fjoin_rx_put),
        .fjoin_rx_get_i   (sm_cfg[s].shift.fjoin_rx_get),
        .cpu_tx_push_i    (cpu_tx_push[s]),
        .cpu_tx_wdata_i   (cpu_tx_wdata[s]),
        .cpu_rx_pop_i     (cpu_rx_pop[s]),
        .cpu_rx_rdata_o   (cpu_rx_rdata[s]),
        .sm_tx_pop_i      (sm_tx_pop[s]),
        .sm_tx_rdata_o    (sm_tx_rdata[s]),
        .sm_rx_push_i     (sm_rx_push[s]),
        .sm_rx_wdata_i    (sm_rx_wdata[s]),
        .sm_rxf_put_en_i  (sm_rxf_put_en[s]),
        .sm_rxf_put_idx_i (sm_rxf_put_idx[s]),
        .sm_rxf_put_data_i(sm_rxf_put_dat[s]),
        .sm_rxf_get_idx_i (sm_rxf_get_idx[s]),
        .sm_rxf_get_data_o(sm_rxf_get_dat[s]),
        .cpu_pg_we_i      (cpu_pg_we[s]),
        .cpu_pg_idx_i     (cpu_pg_idx[s]),
        .cpu_pg_wdata_i   (cpu_pg_wdata[s]),
        .cpu_pg_wbiten_i  (cpu_pg_wbiten[s]),
        .cpu_pg_rdata_o   (cpu_pg_rdata[s]),
        .tx_full_o        (tx_full[s]),
        .tx_empty_o       (tx_empty[s]),
        .tx_level_o       (tx_level[s]),
        .rx_full_o        (rx_full[s]),
        .rx_empty_o       (rx_empty[s]),
        .rx_level_o       (rx_level[s]),
        .tx_over_o        (tx_over[s]),
        .rx_under_o       (rx_under[s])
    );

    pio_sm #(
        .SM_ID(s)
    ) u_sm (
        .clk_i          (clk_i),
        .rst_ni         (rst_ni),
        .sm_enable_i    (sm_enable[s]),
        .sm_restart_i   (sm_restart[s]),
        .clk_en_i       (sm_clk_en[s]),
        .cfg_i          (sm_cfg[s]),
        .pc_o           (sm_pc[s]),
        .imem_instr_i   (sm_imem_instr[s]),
        .cur_instr_o    (sm_cur_instr[s]),
        .force_we_i     (sm_force_we[s]),
        .force_instr_i  (sm_force_instr[s]),
        .exec_stalled_o (sm_exec_stalled[s]),
        .tx_empty_i     (tx_empty[s]),
        .tx_level_i     (tx_level[s]),
        .tx_rdata_i     (sm_tx_rdata[s]),
        .tx_pop_o       (sm_tx_pop[s]),
        .rx_full_i      (rx_full[s]),
        .rx_level_i     (rx_level[s]),
        .rx_push_o      (sm_rx_push[s]),
        .rx_wdata_o     (sm_rx_wdata[s]),
        .rxf_put_en_o   (sm_rxf_put_en[s]),
        .rxf_put_idx_o  (sm_rxf_put_idx[s]),
        .rxf_put_data_o (sm_rxf_put_dat[s]),
        .rxf_get_idx_o  (sm_rxf_get_idx[s]),
        .rxf_get_data_i (sm_rxf_get_dat[s]),
        .tx_stall_o     (tx_stall[s]),
        .rx_stall_o     (rx_stall[s]),
        .irq_flags_i    (irq_flags_q),
        .prev_irq_i     (8'd0),
        .next_irq_i     (8'd0),
        .irq_set_o      (sm_irq_set[s]),
        .irq_clr_o      (sm_irq_clr[s]),
        .prev_irq_set_o (sm_prev_set[s]),
        .prev_irq_clr_o (sm_prev_clr[s]),
        .next_irq_set_o (sm_next_set[s]),
        .next_irq_clr_o (sm_next_clr[s]),
        .gpio_in_i      (gpio_in_eff),
        .pin_wr_o       (sm_pin_wr[s])
    );
  end

  // ---------------------------------------------------------------------------
  // 8-bit SM IRQ flags (priority: SM set / IRQ_FORCE > SM clear > CPU W1C)
  // ---------------------------------------------------------------------------
  always_comb begin : p_irq_flags_comb
    logic [7:0] all_sm_set;
    logic [7:0] all_sm_clr;
    logic [7:0] cpu_w1c;
    logic [7:0] cpu_force;

    all_sm_set = sm_irq_set[0] | sm_irq_set[1] | sm_irq_set[2] | sm_irq_set[3];
    all_sm_clr = sm_irq_clr[0] | sm_irq_clr[1] | sm_irq_clr[2] | sm_irq_clr[3];
    cpu_w1c    = (hwif_out_i.IRQ.req && hwif_out_i.IRQ.req_is_wr)
                 ? (hwif_out_i.IRQ.wr_data.IRQ & hwif_out_i.IRQ.wr_biten.IRQ)
                 : 8'd0;
    cpu_force  = (hwif_out_i.IRQ_FORCE.req && hwif_out_i.IRQ_FORCE.req_is_wr)
                 ? (hwif_out_i.IRQ_FORCE.wr_data.IRQ_FORCE &
                    hwif_out_i.IRQ_FORCE.wr_biten.IRQ_FORCE)
                 : 8'd0;

    irq_flags_d = ((irq_flags_q & ~cpu_w1c) & ~all_sm_clr) | all_sm_set | cpu_force;
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin : p_irq_flags_seq
    if (!rst_ni) begin
      irq_flags_q <= 8'd0;
    end else begin
      irq_flags_q <= irq_flags_d;
    end
  end

  // ---------------------------------------------------------------------------
  // FDEBUG sticky flags: exact per-bit W1C + simultaneous HW event preservation
  // ---------------------------------------------------------------------------
  logic fdbg_wr;
  assign fdbg_wr = hwif_out_i.FDEBUG.req && hwif_out_i.FDEBUG.req_is_wr;

  always_ff @(posedge clk_i or negedge rst_ni) begin : p_fdebug_seq
    if (!rst_ni) begin
      fdebug_rxstall_q <= '0;
      fdebug_rxunder_q <= '0;
      fdebug_txover_q  <= '0;
      fdebug_txstall_q <= '0;
    end else begin
      fdebug_rxstall_q <= (fdebug_rxstall_q & ~(fdbg_wr ? (hwif_out_i.FDEBUG.wr_data.RXSTALL &
                           hwif_out_i.FDEBUG.wr_biten.RXSTALL) : 4'd0)) | rx_stall;
      fdebug_rxunder_q <= (fdebug_rxunder_q & ~(fdbg_wr ? (hwif_out_i.FDEBUG.wr_data.RXUNDER &
                           hwif_out_i.FDEBUG.wr_biten.RXUNDER) : 4'd0)) | rx_under;
      fdebug_txover_q  <= (fdebug_txover_q  & ~(fdbg_wr ? (hwif_out_i.FDEBUG.wr_data.TXOVER  &
                           hwif_out_i.FDEBUG.wr_biten.TXOVER)  : 4'd0)) | tx_over;
      fdebug_txstall_q <= (fdebug_txstall_q & ~(fdbg_wr ? (hwif_out_i.FDEBUG.wr_data.TXSTALL &
                           hwif_out_i.FDEBUG.wr_biten.TXSTALL) : 4'd0)) | tx_stall;
    end
  end

  // ---------------------------------------------------------------------------
  // GPIO output & output-enable priority mux
  //   Priority order (lowest -> highest): SM0 out, SM0 side, SM1 out, ..., SM3 side
  // ---------------------------------------------------------------------------
  always_comb begin : p_gpio_mux
    pad_out_d = pad_out_q;
    pad_oe_d  = pad_oe_q;

    for (int unsigned s = 0; s < NUM_SM; s++) begin
      pad_out_d = (pad_out_d & ~sm_pin_wr[s].out_pins.mask) |
                  (sm_pin_wr[s].out_pins.val & sm_pin_wr[s].out_pins.mask);
      pad_out_d = (pad_out_d & ~sm_pin_wr[s].side_pins.mask) |
                  (sm_pin_wr[s].side_pins.val & sm_pin_wr[s].side_pins.mask);

      pad_oe_d  = (pad_oe_d & ~sm_pin_wr[s].out_dirs.mask) |
                  (sm_pin_wr[s].out_dirs.val & sm_pin_wr[s].out_dirs.mask);
      pad_oe_d  = (pad_oe_d & ~sm_pin_wr[s].side_dirs.mask) |
                  (sm_pin_wr[s].side_dirs.val & sm_pin_wr[s].side_dirs.mask);
    end
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin : p_gpio_out_seq
    if (!rst_ni) begin
      pad_out_q <= '0;
      pad_oe_q  <= '0;
    end else begin
      pad_out_q <= pad_out_d;
      pad_oe_q  <= pad_oe_d;
    end
  end

  assign gpio_out_o = pad_out_q;
  assign gpio_oe_o  = pad_oe_q;

  // Decode CPU -> core write/read strobes outside p_csr_hwif so Verilator does
  // not see a false combinational loop through SM stall or FIFO readback outputs.
  for (genvar s = 0; s < NUM_SM; s++) begin : gen_csr_dec
    assign cpu_tx_push[s]    = hwif_out_i.TXF[s].req && hwif_out_i.TXF[s].req_is_wr;
    assign cpu_tx_wdata[s]   = hwif_out_i.TXF[s].wr_data.DATA;
    assign cpu_rx_pop[s]     = hwif_out_i.RXF[s].req && !hwif_out_i.RXF[s].req_is_wr;
    assign sm_force_we[s]    = hwif_out_i.SM[s].INSTR.req && hwif_out_i.SM[s].INSTR.req_is_wr;
    assign sm_force_instr[s] = hwif_out_i.SM[s].INSTR.wr_data.INSTR;
  end

  always_comb begin : p_putget_dec
    for (int unsigned s = 0; s < NUM_SM; s++) begin
      cpu_pg_we[s]     = 1'b0;
      cpu_pg_idx[s]    = 2'd0;
      cpu_pg_wdata[s]  = 32'd0;
      cpu_pg_wbiten[s] = 32'd0;
      for (int unsigned e = 0; e < FIFO_DEPTH; e++) begin
        if (hwif_out_i.RXF_PUTGET[s*4+e].req) begin
          cpu_pg_idx[s] = 2'(e);
          if (hwif_out_i.RXF_PUTGET[s*4+e].req_is_wr) begin
            cpu_pg_we[s]     = 1'b1;
            cpu_pg_wdata[s]  = hwif_out_i.RXF_PUTGET[s*4+e].wr_data.DATA;
            cpu_pg_wbiten[s] = hwif_out_i.RXF_PUTGET[s*4+e].wr_biten.DATA;
          end
        end
      end
    end
  end

  // ---------------------------------------------------------------------------
  // CSR hardware interface wiring (external registers & status readback)
  // ---------------------------------------------------------------------------
  always_comb begin : p_csr_hwif
    logic [3:0] intr_rxnempty;
    logic [3:0] intr_txnfull;
    logic [7:0] intr_sm;
    logic [3:0] ints_rxnempty [2];
    logic [3:0] ints_txnfull  [2];
    logic [7:0] ints_sm       [2];

    hwif_in_o = '{default: '0};

    // FSTAT
    hwif_in_o.FSTAT.RXFULL.next  = rx_full;
    hwif_in_o.FSTAT.RXEMPTY.next = rx_empty;
    hwif_in_o.FSTAT.TXFULL.next  = tx_full;
    hwif_in_o.FSTAT.TXEMPTY.next = tx_empty;

    // External FDEBUG (per-bit W1C + simultaneous HW event set)
    hwif_in_o.FDEBUG.rd_ack                  =
        hwif_out_i.FDEBUG.req && !hwif_out_i.FDEBUG.req_is_wr;
    hwif_in_o.FDEBUG.wr_ack                  = hwif_out_i.FDEBUG.req && hwif_out_i.FDEBUG.req_is_wr;
    hwif_in_o.FDEBUG.rd_data.RXSTALL         = fdebug_rxstall_q;
    hwif_in_o.FDEBUG.rd_data.RXUNDER         = fdebug_rxunder_q;
    hwif_in_o.FDEBUG.rd_data.TXOVER          = fdebug_txover_q;
    hwif_in_o.FDEBUG.rd_data.TXSTALL         = fdebug_txstall_q;
    hwif_in_o.FDEBUG.rd_data._reserved_7_4   = 4'd0;
    hwif_in_o.FDEBUG.rd_data._reserved_15_12 = 4'd0;
    hwif_in_o.FDEBUG.rd_data._reserved_23_20 = 4'd0;
    hwif_in_o.FDEBUG.rd_data._reserved_31_28 = 4'd0;

    // FLEVEL
    hwif_in_o.FLEVEL.TX0.next = tx_level[0];
    hwif_in_o.FLEVEL.RX0.next = rx_level[0];
    hwif_in_o.FLEVEL.TX1.next = tx_level[1];
    hwif_in_o.FLEVEL.RX1.next = rx_level[1];
    hwif_in_o.FLEVEL.TX2.next = tx_level[2];
    hwif_in_o.FLEVEL.RX2.next = rx_level[2];
    hwif_in_o.FLEVEL.TX3.next = tx_level[3];
    hwif_in_o.FLEVEL.RX3.next = rx_level[3];

    // External TXF / RXF (combinational 0-wait-state ack)
    for (int unsigned s = 0; s < NUM_SM; s++) begin
      hwif_in_o.TXF[s].wr_ack      = hwif_out_i.TXF[s].req;

      hwif_in_o.RXF[s].rd_ack      = hwif_out_i.RXF[s].req;
      hwif_in_o.RXF[s].rd_data.DATA = cpu_rx_rdata[s];
    end

    // External IRQ & IRQ_FORCE
    hwif_in_o.IRQ.rd_ack              = hwif_out_i.IRQ.req && !hwif_out_i.IRQ.req_is_wr;
    hwif_in_o.IRQ.wr_ack              = hwif_out_i.IRQ.req && hwif_out_i.IRQ.req_is_wr;
    hwif_in_o.IRQ.rd_data.IRQ         = irq_flags_q;
    hwif_in_o.IRQ.rd_data._reserved_31_8 = 24'd0;
    hwif_in_o.IRQ_FORCE.wr_ack        = hwif_out_i.IRQ_FORCE.req;

    // Debug pad readback
    hwif_in_o.DBG_PADOUT.DBG_PADOUT.next = pad_out_q;
    hwif_in_o.DBG_PADOE.DBG_PADOE.next   = pad_oe_q;

    // External INSTR_MEM[0..31] write port
    imem_we    = 1'b0;
    imem_waddr = 5'd0;
    imem_wdata = 16'd0;
    for (int unsigned i = 0; i < IMEM_DEPTH; i++) begin
      hwif_in_o.INSTR_MEM[i].wr_ack = hwif_out_i.INSTR_MEM[i].req;
      if (hwif_out_i.INSTR_MEM[i].req && hwif_out_i.INSTR_MEM[i].req_is_wr) begin
        imem_we    = 1'b1;
        imem_waddr = 5'(i);
        imem_wdata = hwif_out_i.INSTR_MEM[i].wr_data.INSTR_MEM;
      end
    end

    // Per-SM status, forced instruction, and FJOIN_RX_PUT/GET hardware clear
    for (int unsigned s = 0; s < NUM_SM; s++) begin
      hwif_in_o.SM[s].EXECCTRL.EXEC_STALLED.next = sm_exec_stalled[s];
      hwif_in_o.SM[s].ADDR.ADDR.next             = sm_pc[s];

      hwif_in_o.SM[s].SHIFTCTRL.FJOIN_TX.hwclr =
          hwif_out_i.SM[s].SHIFTCTRL.FJOIN_RX_PUT.value |
          hwif_out_i.SM[s].SHIFTCTRL.FJOIN_RX_GET.value;
      hwif_in_o.SM[s].SHIFTCTRL.FJOIN_RX.hwclr =
          hwif_out_i.SM[s].SHIFTCTRL.FJOIN_RX_PUT.value |
          hwif_out_i.SM[s].SHIFTCTRL.FJOIN_RX_GET.value;

      hwif_in_o.SM[s].INSTR.wr_ack = sm_force_we[s];
      hwif_in_o.SM[s].INSTR.rd_ack =
          hwif_out_i.SM[s].INSTR.req && !hwif_out_i.SM[s].INSTR.req_is_wr;
      hwif_in_o.SM[s].INSTR.rd_data.INSTR          = sm_cur_instr[s];
      hwif_in_o.SM[s].INSTR.rd_data._reserved_31_16 = 16'd0;
    end

    // External RXF_PUTGET[0..15] readback & acks (request decode is in p_putget_dec)
    for (int unsigned s = 0; s < NUM_SM; s++) begin
      for (int unsigned e = 0; e < FIFO_DEPTH; e++) begin
        hwif_in_o.RXF_PUTGET[s*4+e].wr_ack =
            hwif_out_i.RXF_PUTGET[s*4+e].req && hwif_out_i.RXF_PUTGET[s*4+e].req_is_wr;
        hwif_in_o.RXF_PUTGET[s*4+e].rd_ack =
            hwif_out_i.RXF_PUTGET[s*4+e].req && !hwif_out_i.RXF_PUTGET[s*4+e].req_is_wr;
        hwif_in_o.RXF_PUTGET[s*4+e].rd_data.DATA = cpu_pg_rdata[s];
      end
    end

    // System interrupts: INTR, IRQ0_INTS, IRQ1_INTS -> irq_o[1:0]
    intr_rxnempty = ~rx_empty;
    intr_txnfull  = ~tx_full;
    intr_sm       = irq_flags_q;

    hwif_in_o.INTR.RXNEMPTY.next = intr_rxnempty;
    hwif_in_o.INTR.TXNFULL.next  = intr_txnfull;
    hwif_in_o.INTR.SM.next       = intr_sm;

    for (int unsigned k = 0; k < 2; k++) begin
      ints_rxnempty[k] = (intr_rxnempty & hwif_out_i.IRQ_CTRL[k].INTE.RXNEMPTY.value) |
                          hwif_out_i.IRQ_CTRL[k].INTF.RXNEMPTY.value;
      ints_txnfull[k]  = (intr_txnfull  & hwif_out_i.IRQ_CTRL[k].INTE.TXNFULL.value) |
                          hwif_out_i.IRQ_CTRL[k].INTF.TXNFULL.value;
      ints_sm[k]       = (intr_sm       & hwif_out_i.IRQ_CTRL[k].INTE.SM.value) |
                          hwif_out_i.IRQ_CTRL[k].INTF.SM.value;

      hwif_in_o.IRQ_CTRL[k].INTS.RXNEMPTY.next = ints_rxnempty[k];
      hwif_in_o.IRQ_CTRL[k].INTS.TXNFULL.next  = ints_txnfull[k];
      hwif_in_o.IRQ_CTRL[k].INTS.SM.next       = ints_sm[k];

      irq_o[k] = (|ints_rxnempty[k]) | (|ints_txnfull[k]) | (|ints_sm[k]);
    end
  end

endmodule : pio_core
