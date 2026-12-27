// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Copyright (c) Mohamed AARAB
//
/// @file pio_sm.sv
/// @brief Single RP2350-compatible PIO state machine ("PIO version 1").
/// @details Executes the complete 9-instruction RP2350 PIO ISA:
///          JMP, WAIT (GPIO/PIN/IRQ/JMPPIN), IN, OUT, PUSH, PULL,
///          MOV (incl. PINDIRS and v1 RXFIFO[y|idx] put/get), IRQ (THIS/REL/
///          PREV/NEXT), and SET.
///
///          Key cycle-exact behaviours implemented:
///          - Side-set fires on the first cycle of an instruction even if it
///            stalls, and is suppressed on subsequent stalled cycles.
///          - Delay counter starts only after the instruction completes.
///          - `JMP X--` / `JMP Y--` test the value before decrementing.
///          - `WAIT 1 IRQ` clears the flag upon completion.
///          - Autopush and autopull (including same-cycle post-OUT refill and
///            background OSR refill when enabled).
///          - Forced execution via `SMx_INSTR` (runs immediately on `clk_i`,
///            even when `sm_enable_i == 0`, and sets `exec_stalled_o` if stalled).
///          - `OUT EXEC` / `MOV EXEC` (executes the target instruction on the
///            next SM clock enable without advancing PC a second time).

module pio_sm
  import ahb5_pio_pkg::*;
#(
    parameter int unsigned SM_ID = 0
) (
    input  logic        clk_i,
    input  logic        rst_ni,

    // Global / per-SM control
    input  logic        sm_enable_i,
    input  logic        sm_restart_i,
    input  logic        clk_en_i,
    input  pio_sm_cfg_t cfg_i,

    // Instruction memory read port
    output logic [4:0]  pc_o,
    input  logic [15:0] imem_instr_i,
    /// Currently active instruction (forced / EXEC / IMEM[PC]) for SMx_INSTR readback.
    output logic [15:0] cur_instr_o,

    // Forced instruction execution (from SMx_INSTR write)
    input  logic        force_we_i,
    input  logic [15:0] force_instr_i,
    output logic        exec_stalled_o,

    // TX / RX FIFO interface (to pio_fifo)
    input  logic        tx_empty_i,
    input  logic [3:0]  tx_level_i,
    input  logic [31:0] tx_rdata_i,
    output logic        tx_pop_o,

    input  logic        rx_full_i,
    input  logic [3:0]  rx_level_i,
    output logic        rx_push_o,
    output logic [31:0] rx_wdata_o,

    // RP2350 RX FIFO random-access PUT / GET
    output logic        rxf_put_en_o,
    output logic [1:0]  rxf_put_idx_o,
    output logic [31:0] rxf_put_data_o,
    output logic [1:0]  rxf_get_idx_o,
    input  logic [31:0] rxf_get_data_i,

    // FIFO stall debug pulses (to FDEBUG)
    output logic        tx_stall_o,
    output logic        rx_stall_o,

    // IRQ flags (this block + optional prev/next block inputs)
    input  logic [7:0]  irq_flags_i,
    input  logic [7:0]  prev_irq_i,
    input  logic [7:0]  next_irq_i,
    output logic [7:0]  irq_set_o,
    output logic [7:0]  irq_clr_o,
    output logic [7:0]  prev_irq_set_o,
    output logic [7:0]  prev_irq_clr_o,
    output logic [7:0]  next_irq_set_o,
    output logic [7:0]  next_irq_clr_o,

    // Synchronized (or bypassed) GPIO inputs
    input  logic [31:0] gpio_in_i,

    // Masked pin & direction writes (resolved by priority mux in ahb5_pio_core)
    output sm_pin_wr_t  pin_wr_o
);

  // ---------------------------------------------------------------------------
  // Architectural state registers
  // ---------------------------------------------------------------------------
  logic [4:0]  pc_q, pc_d;
  logic [31:0] x_q, x_d;
  logic [31:0] y_q, y_d;
  logic [31:0] isr_q, isr_d;
  logic [31:0] osr_q, osr_d;
  logic [5:0]  isr_cnt_q, isr_cnt_d;  ///< 0..32 bits shifted into ISR.
  logic [5:0]  osr_cnt_q, osr_cnt_d;  ///< 0..32 bits shifted out of OSR (32 = empty).
  logic [4:0]  delay_q, delay_d;

  // Execution control state
  logic        stalled_q, stalled_d;
  logic        irq_wait_q, irq_wait_d;
  logic        forced_valid_q, forced_valid_d;
  logic [15:0] forced_instr_q, forced_instr_d;
  logic        forced_stalled_q, forced_stalled_d;
  logic        exec_pending_q, exec_pending_d;
  logic [15:0] exec_instr_q, exec_instr_d;

  // OUT_STICKY latched pin/pindir writes
  pin_wr_t     sticky_pins_q, sticky_pins_d;
  pin_wr_t     sticky_dirs_q, sticky_dirs_d;

  assign pc_o           = pc_q;
  assign exec_stalled_o = forced_stalled_q;

  // Tie off cfg_i fields consumed by sibling modules (pio_clkdiv, pio_fifo).
  logic _unused_ok;
  assign _unused_ok = &{1'b0, cfg_i.clkdiv, cfg_i.shift.fjoin_tx, cfg_i.shift.fjoin_rx};

  // ---------------------------------------------------------------------------
  // Threshold & pin-input helpers
  // ---------------------------------------------------------------------------
  logic [5:0]  push_thresh;
  logic [5:0]  pull_thresh;
  logic [5:0]  in_count_eff;
  logic [31:0] in_pins_masked;

  assign push_thresh    = count32(cfg_i.shift.push_thresh);
  assign pull_thresh    = count32(cfg_i.shift.pull_thresh);
  assign in_count_eff   = count32(cfg_i.shift.in_count);
  assign in_pins_masked = rotr32(gpio_in_i, cfg_i.pin.in_base) & lsb_mask(in_count_eff);

  // ---------------------------------------------------------------------------
  // Active instruction selection & side-set / delay decoding
  // ---------------------------------------------------------------------------
  logic   run_forced;
  logic   run_exec;
  logic   run_normal;
  logic   do_execute;
  instr_t cur_instr;

  assign run_forced = !sm_restart_i && forced_valid_q;
  assign run_exec   = !sm_restart_i && !run_forced && sm_enable_i && clk_en_i && exec_pending_q;
  assign run_normal = !sm_restart_i && !run_forced && sm_enable_i && clk_en_i && !exec_pending_q &&
                      (delay_q == 5'd0);
  assign do_execute = run_forced || run_exec || run_normal;

  always_comb begin : p_instr_sel
    if (run_forced) begin
      cur_instr = instr_t'(forced_instr_q);
    end else if (run_exec) begin
      cur_instr = instr_t'(exec_instr_q);
    end else begin
      cur_instr = instr_t'(imem_instr_i);
    end
  end

  // Drive RX FIFO random-access read index outside p_sm_exec to avoid a
  // combinational dependency cycle through rxf_get_data_i.
  assign rxf_get_idx_o = cur_instr.arg2[3] ? cur_instr.arg2[1:0] : y_q[1:0];
  assign cur_instr_o   = forced_valid_q ? forced_instr_q
                       : (exec_pending_q ? exec_instr_q : imem_instr_i);

  // Decode delay and side-set fields from cur_instr.delay_side[4:0].
  logic [2:0] ss_cnt_clamped;
  logic [2:0] ss_data_bits;
  logic [2:0] dly_bits;
  logic [4:0] instr_delay;
  logic       ss_active;
  logic [4:0] ss_data;

  always_comb begin : p_sideset_decode
    ss_cnt_clamped = (cfg_i.pin.sideset_count > 3'd5) ? 3'd5 : cfg_i.pin.sideset_count;
    dly_bits       = 3'd5 - ss_cnt_clamped;
    if (cfg_i.exec.side_en) begin
      ss_data_bits = (ss_cnt_clamped > 3'd0) ? (ss_cnt_clamped - 3'd1) : 3'd0;
    end else begin
      ss_data_bits = ss_cnt_clamped;
    end

    instr_delay = cur_instr.delay_side & 5'(lsb_mask({3'd0, dly_bits}));
    ss_active   = (ss_data_bits > 3'd0) && (!cfg_i.exec.side_en || cur_instr.delay_side[4]);
    ss_data     = (cur_instr.delay_side >> dly_bits) & 5'(lsb_mask({3'd0, ss_data_bits}));
  end

  // ---------------------------------------------------------------------------
  // Combinational execution engine
  // ---------------------------------------------------------------------------
  always_comb begin : p_sm_exec
    // Local temporaries (must be assigned before read in always_comb).
    logic        stalled;
    logic        pc_override;
    logic [4:0]  pc_target;
    logic        exec_set;
    logic        explicit_osr_write;
    logic [5:0]  bit_cnt;
    logic [31:0] src_val;
    logic [31:0] src_bits;
    logic [31:0] isr_new;
    logic [5:0]  isr_cnt_new;
    logic [31:0] out_data;
    logic [31:0] osr_new;
    logic [5:0]  osr_cnt_new;
    logic [31:0] mov_val;
    logic        jmp_taken;
    logic        wait_bit;
    logic        wait_pol;
    irq_mode_e   irq_mode;
    logic [2:0]  irq_idx;
    logic        irq_val;
    logic [2:0]  st_irq_idx;
    logic [1:0]  st_irq_blk;
    logic        st_irq_val;
    logic        inline_en_ok;
    logic [31:0] out_mask;
    logic [31:0] out_val_rot;
    logic [31:0] set_mask;
    logic [31:0] set_val_rot;
    logic [31:0] ss_mask;
    logic [31:0] ss_val_rot;
    pin_wr_t     new_out_pins;
    pin_wr_t     new_out_dirs;
    logic [4:0]  jmppin_idx;
    logic [1:0]  rxf_idx;

    // Default next-state values (hold current state).
    pc_d             = pc_q;
    x_d              = x_q;
    y_d              = y_q;
    isr_d            = isr_q;
    osr_d            = osr_q;
    isr_cnt_d        = isr_cnt_q;
    osr_cnt_d        = osr_cnt_q;
    delay_d          = delay_q;
    stalled_d        = stalled_q;
    irq_wait_d       = irq_wait_q;
    forced_valid_d   = forced_valid_q;
    forced_instr_d   = forced_instr_q;
    forced_stalled_d = forced_stalled_q;
    exec_pending_d   = exec_pending_q;
    exec_instr_d     = exec_instr_q;
    sticky_pins_d    = sticky_pins_q;
    sticky_dirs_d    = sticky_dirs_q;

    // Default outputs.
    tx_pop_o       = 1'b0;
    rx_push_o      = 1'b0;
    rx_wdata_o     = 32'd0;
    rxf_put_en_o   = 1'b0;
    rxf_put_idx_o  = 2'd0;
    rxf_put_data_o = isr_q;
    tx_stall_o     = 1'b0;
    rx_stall_o     = 1'b0;

    irq_set_o      = 8'd0;
    irq_clr_o      = 8'd0;
    prev_irq_set_o = 8'd0;
    prev_irq_clr_o = 8'd0;
    next_irq_set_o = 8'd0;
    next_irq_clr_o = 8'd0;

    pin_wr_o       = '0;
    new_out_pins   = '0;
    new_out_dirs   = '0;

    // Default temporaries.
    stalled            = 1'b0;
    pc_override        = 1'b0;
    pc_target          = 5'd0;
    exec_set           = 1'b0;
    explicit_osr_write = 1'b0;
    bit_cnt            = count32(cur_instr.arg2);
    src_val            = 32'd0;
    src_bits           = 32'd0;
    isr_new            = isr_q;
    isr_cnt_new        = isr_cnt_q;
    out_data           = 32'd0;
    osr_new            = osr_q;
    osr_cnt_new        = osr_cnt_q;
    mov_val            = 32'd0;
    jmp_taken          = 1'b0;
    wait_bit           = 1'b0;
    wait_pol           = cur_instr.arg1[2];
    irq_mode           = irq_mode_e'(cur_instr.arg2[4:3]);
    irq_idx            = (irq_mode == IRQ_MODE_REL)
                         ? {cur_instr.arg2[2], 2'(cur_instr.arg2[1:0] + 2'(SM_ID))}
                         : cur_instr.arg2[2:0];
    irq_val            = 1'b0;
    st_irq_idx         = cfg_i.exec.status_n[2:0];
    st_irq_blk         = cfg_i.exec.status_n[4:3];
    st_irq_val         = 1'b0;
    inline_en_ok       = 1'b1;
    out_mask           = rotl32(lsb_mask(cfg_i.pin.out_count), cfg_i.pin.out_base);
    out_val_rot        = 32'd0;
    set_mask           = rotl32(lsb_mask({3'd0, cfg_i.pin.set_count}), cfg_i.pin.set_base);
    set_val_rot        = rotl32({27'd0, cur_instr.arg2}, cfg_i.pin.set_base);
    ss_mask            = rotl32(lsb_mask({3'd0, ss_data_bits}), cfg_i.pin.sideset_base);
    ss_val_rot         = rotl32({27'd0, ss_data}, cfg_i.pin.sideset_base);
    jmppin_idx         = cfg_i.exec.jmp_pin + {3'd0, cur_instr.arg2[1:0]};
    rxf_idx            = cur_instr.arg2[3] ? cur_instr.arg2[1:0] : y_q[1:0];

    // Resolve IRQ flag value for WAIT IRQ / IRQ WAIT.
    unique case (irq_mode)
      IRQ_MODE_PREV: irq_val = prev_irq_i[irq_idx];
      IRQ_MODE_NEXT: irq_val = next_irq_i[irq_idx];
      default:       irq_val = irq_flags_i[irq_idx];
    endcase

    // Resolve IRQ flag value for MOV dst, STATUS (STATUS_SEL == STATUS_IRQ).
    unique case (st_irq_blk)
      2'd1:    st_irq_val = prev_irq_i[st_irq_idx];
      2'd2:    st_irq_val = next_irq_i[st_irq_idx];
      default: st_irq_val = irq_flags_i[st_irq_idx];
    endcase

    // Start with OUT_STICKY replay if enabled (suppressed during sm_restart_i).
    if (!sm_restart_i && cfg_i.exec.out_sticky) begin
      pin_wr_o.out_pins = sticky_pins_q;
      pin_wr_o.out_dirs = sticky_dirs_q;
    end

    // -------------------------------------------------------------------------
    // Main execution path
    // -------------------------------------------------------------------------
    if (do_execute) begin
      // Side-set applies on the first attempt of an instruction, even if it stalls.
      if (ss_active && !stalled_q) begin
        if (cfg_i.exec.side_pindir) begin
          pin_wr_o.side_dirs.val  = ss_val_rot;
          pin_wr_o.side_dirs.mask = ss_mask;
        end else begin
          pin_wr_o.side_pins.val  = ss_val_rot;
          pin_wr_o.side_pins.mask = ss_mask;
        end
      end

      unique case (cur_instr.op)
        // ---------------------------------------------------------------------
        // JMP
        // ---------------------------------------------------------------------
        OP_JMP: begin
          unique case (jmp_cond_e'(cur_instr.arg1))
            JMP_ALWAYS:   jmp_taken = 1'b1;
            JMP_X_ZERO:   jmp_taken = (x_q == 32'd0);
            JMP_X_DEC: begin
              jmp_taken = (x_q != 32'd0);
              x_d       = x_q - 32'd1;
            end
            JMP_Y_ZERO:   jmp_taken = (y_q == 32'd0);
            JMP_Y_DEC: begin
              jmp_taken = (y_q != 32'd0);
              y_d       = y_q - 32'd1;
            end
            JMP_X_NE_Y:   jmp_taken = (x_q != y_q);
            JMP_PIN:      jmp_taken = gpio_in_i[cfg_i.exec.jmp_pin];
            JMP_OSR_NEMP: jmp_taken = (osr_cnt_q < pull_thresh);
            default:      jmp_taken = 1'b0;
          endcase

          if (jmp_taken) begin
            pc_override = 1'b1;
            pc_target   = cur_instr.arg2;
          end
        end

        // ---------------------------------------------------------------------
        // WAIT
        // ---------------------------------------------------------------------
        OP_WAIT: begin
          unique case (wait_src_e'(cur_instr.arg1[1:0]))
            WAIT_GPIO:   wait_bit = gpio_in_i[cur_instr.arg2];
            WAIT_PIN:    wait_bit = in_pins_masked[cur_instr.arg2];
            WAIT_IRQ:    wait_bit = irq_val;
            WAIT_JMPPIN: wait_bit = gpio_in_i[jmppin_idx];
            default:     wait_bit = 1'b0;
          endcase

          if (wait_bit != wait_pol) begin
            stalled = 1'b1;
          end else if ((wait_src_e'(cur_instr.arg1[1:0]) == WAIT_IRQ) && wait_pol) begin
            // WAIT 1 IRQ clears the flag upon completion.
            unique case (irq_mode)
              IRQ_MODE_PREV: prev_irq_clr_o[irq_idx] = 1'b1;
              IRQ_MODE_NEXT: next_irq_clr_o[irq_idx] = 1'b1;
              default:       irq_clr_o[irq_idx]      = 1'b1;
            endcase
          end
        end

        // ---------------------------------------------------------------------
        // IN
        // ---------------------------------------------------------------------
        OP_IN: begin
          unique case (in_src_e'(cur_instr.arg1))
            IN_PINS: src_val = in_pins_masked;
            IN_X:    src_val = x_q;
            IN_Y:    src_val = y_q;
            IN_NULL: src_val = 32'd0;
            IN_ISR:  src_val = isr_q;
            IN_OSR:  src_val = osr_q;
            default: src_val = 32'd0;
          endcase

          src_bits = src_val & lsb_mask(bit_cnt);
          if (cfg_i.shift.in_shiftdir) begin
            isr_new = (isr_q >> bit_cnt) | (src_bits << (6'd32 - bit_cnt));
          end else begin
            isr_new = (isr_q << bit_cnt) | src_bits;
          end
          isr_cnt_new = ((isr_cnt_q + bit_cnt) > 6'd32) ? 6'd32 : (isr_cnt_q + bit_cnt);

          if (cfg_i.shift.autopush && (isr_cnt_new >= push_thresh)) begin
            if (rx_full_i) begin
              stalled    = 1'b1;
              rx_stall_o = 1'b1;
            end else begin
              rx_push_o  = 1'b1;
              rx_wdata_o = isr_new;
              isr_d      = 32'd0;
              isr_cnt_d  = 6'd0;
            end
          end else begin
            isr_d     = isr_new;
            isr_cnt_d = isr_cnt_new;
          end
        end

        // ---------------------------------------------------------------------
        // OUT
        // ---------------------------------------------------------------------
        OP_OUT: begin
          if (cfg_i.shift.autopull && (osr_cnt_q >= pull_thresh)) begin
            // OSR is empty at start of OUT: stall (and refill if TX has data).
            stalled = 1'b1;
            if (tx_empty_i) begin
              tx_stall_o = 1'b1;
            end else begin
              tx_pop_o           = 1'b1;
              osr_d              = tx_rdata_i;
              osr_cnt_d          = 6'd0;
              explicit_osr_write = 1'b1;
            end
          end else begin
            if (cfg_i.shift.out_shiftdir) begin
              out_data = osr_q & lsb_mask(bit_cnt);
              osr_new  = osr_q >> bit_cnt;
            end else begin
              out_data = osr_q >> (6'd32 - bit_cnt);
              osr_new  = osr_q << bit_cnt;
            end
            osr_cnt_new = ((osr_cnt_q + bit_cnt) > 6'd32) ? 6'd32 : (osr_cnt_q + bit_cnt);

            // Same-cycle post-OUT autopull refill if threshold reached and TX non-empty.
            if (cfg_i.shift.autopull && (osr_cnt_new >= pull_thresh) && !tx_empty_i) begin
              tx_pop_o           = 1'b1;
              osr_d              = tx_rdata_i;
              osr_cnt_d          = 6'd0;
              explicit_osr_write = 1'b1;
            end else begin
              osr_d     = osr_new;
              osr_cnt_d = osr_cnt_new;
            end

            inline_en_ok = !cfg_i.exec.inline_out_en || out_data[cfg_i.exec.out_en_sel];
            out_val_rot  = rotl32(out_data, cfg_i.pin.out_base);

            unique case (out_dst_e'(cur_instr.arg1))
              OUT_PINS: begin
                if (inline_en_ok) begin
                  new_out_pins.val  = out_val_rot;
                  new_out_pins.mask = out_mask;
                  pin_wr_o.out_pins = new_out_pins;
                  sticky_pins_d     = new_out_pins;
                end else if (cfg_i.exec.out_sticky) begin
                  sticky_pins_d     = '0;
                  pin_wr_o.out_pins = '0;
                end
              end
              OUT_X:    x_d = out_data;
              OUT_Y:    y_d = out_data;
              OUT_NULL: begin end
              OUT_PINDIRS: begin
                if (inline_en_ok) begin
                  new_out_dirs.val  = out_val_rot;
                  new_out_dirs.mask = out_mask;
                  pin_wr_o.out_dirs = new_out_dirs;
                  sticky_dirs_d     = new_out_dirs;
                end else if (cfg_i.exec.out_sticky) begin
                  sticky_dirs_d     = '0;
                  pin_wr_o.out_dirs = '0;
                end
              end
              OUT_PC: begin
                pc_override = 1'b1;
                pc_target   = out_data[4:0];
              end
              OUT_ISR: begin
                isr_d     = out_data;
                isr_cnt_d = bit_cnt;
              end
              OUT_EXEC: begin
                exec_pending_d = 1'b1;
                exec_instr_d   = out_data[15:0];
                exec_set       = 1'b1;
              end
              default: begin end
            endcase
          end
        end

        // ---------------------------------------------------------------------
        // PUSH / PULL and RP2350 MOV rxfifo[y|idx]
        // ---------------------------------------------------------------------
        OP_PUSHPULL: begin
          if (cur_instr.arg2[4]) begin
            // RP2350 v1 random-access RX FIFO PUT / GET.
            if (!cur_instr.arg1[2]) begin
              // MOV rxfifo[y|idx], ISR
              rxf_put_en_o   = cfg_i.shift.fjoin_rx_put;
              rxf_put_idx_o  = rxf_idx;
              rxf_put_data_o = isr_q;
            end else begin
              // MOV OSR, rxfifo[y|idx]
              osr_d              = cfg_i.shift.fjoin_rx_get ? rxf_get_data_i : 32'd0;
              osr_cnt_d          = 6'd0;
              explicit_osr_write = 1'b1;
            end
          end else if (!cur_instr.arg1[2]) begin
            // PUSH (arg1[1] = if_full, arg1[0] = block)
            if (cur_instr.arg1[1] && (isr_cnt_q < push_thresh)) begin
              // PUSH IFFULL when not full: do nothing.
            end else if (rx_full_i) begin
              if (cur_instr.arg1[0]) begin
                stalled    = 1'b1;
                rx_stall_o = 1'b1;
              end else begin
                // Non-blocking PUSH into full RX FIFO discards ISR.
                isr_d     = 32'd0;
                isr_cnt_d = 6'd0;
              end
            end else begin
              rx_push_o  = 1'b1;
              rx_wdata_o = isr_q;
              isr_d      = 32'd0;
              isr_cnt_d  = 6'd0;
            end
          end else begin
            // PULL (arg1[1] = if_empty, arg1[0] = block)
            if (cur_instr.arg1[1] && (osr_cnt_q < pull_thresh)) begin
              // PULL IFEMPTY when not empty: do nothing.
            end else if (tx_empty_i) begin
              if (cur_instr.arg1[0]) begin
                stalled    = 1'b1;
                tx_stall_o = 1'b1;
              end else begin
                // Non-blocking PULL from empty TX FIFO copies X into OSR.
                osr_d              = x_q;
                osr_cnt_d          = 6'd0;
                explicit_osr_write = 1'b1;
              end
            end else begin
              tx_pop_o           = 1'b1;
              osr_d              = tx_rdata_i;
              osr_cnt_d          = 6'd0;
              explicit_osr_write = 1'b1;
            end
          end
        end

        // ---------------------------------------------------------------------
        // MOV
        // ---------------------------------------------------------------------
        OP_MOV: begin
          unique case (mov_src_e'(cur_instr.arg2[2:0]))
            MOVS_PINS:   src_val = in_pins_masked;
            MOVS_X:      src_val = x_q;
            MOVS_Y:      src_val = y_q;
            MOVS_NULL:   src_val = 32'd0;
            MOVS_STATUS: begin
              unique case (cfg_i.exec.status_sel)
                STATUS_TXLEVEL: src_val = ({1'b0, tx_level_i} < cfg_i.exec.status_n)
                                          ? 32'hFFFF_FFFF : 32'd0;
                STATUS_RXLEVEL: src_val = ({1'b0, rx_level_i} < cfg_i.exec.status_n)
                                          ? 32'hFFFF_FFFF : 32'd0;
                STATUS_IRQ:     src_val = st_irq_val ? 32'hFFFF_FFFF : 32'd0;
                default:        src_val = 32'd0;
              endcase
            end
            MOVS_ISR:    src_val = isr_q;
            MOVS_OSR:    src_val = osr_q;
            default:     src_val = 32'd0;
          endcase

          unique case (mov_op_e'(cur_instr.arg2[4:3]))
            MOVOP_NONE:    mov_val = src_val;
            MOVOP_INVERT:  mov_val = ~src_val;
            MOVOP_REVERSE: mov_val = bitrev32(src_val);
            default:       mov_val = src_val;
          endcase

          out_val_rot = rotl32(mov_val, cfg_i.pin.out_base);

          unique case (mov_dst_e'(cur_instr.arg1))
            MOVD_PINS: begin
              new_out_pins.val  = out_val_rot;
              new_out_pins.mask = out_mask;
              pin_wr_o.out_pins = new_out_pins;
              sticky_pins_d     = new_out_pins;
            end
            MOVD_X: x_d = mov_val;
            MOVD_Y: y_d = mov_val;
            MOVD_PINDIRS: begin
              new_out_dirs.val  = out_val_rot;
              new_out_dirs.mask = out_mask;
              pin_wr_o.out_dirs = new_out_dirs;
              sticky_dirs_d     = new_out_dirs;
            end
            MOVD_EXEC: begin
              exec_pending_d = 1'b1;
              exec_instr_d   = mov_val[15:0];
              exec_set       = 1'b1;
            end
            MOVD_PC: begin
              pc_override = 1'b1;
              pc_target   = mov_val[4:0];
            end
            MOVD_ISR: begin
              isr_d     = mov_val;
              isr_cnt_d = 6'd0;
            end
            MOVD_OSR: begin
              osr_d              = mov_val;
              osr_cnt_d          = 6'd0;
              explicit_osr_write = 1'b1;
            end
            default: begin end
          endcase
        end

        // ---------------------------------------------------------------------
        // IRQ (arg1[1:0]: 00=SET, 01=WAIT, 10=CLEAR)
        // ---------------------------------------------------------------------
        OP_IRQ: begin
          unique case (cur_instr.arg1[1:0])
            2'b00: begin
              // IRQ SET (nowait)
              unique case (irq_mode)
                IRQ_MODE_PREV: prev_irq_set_o[irq_idx] = 1'b1;
                IRQ_MODE_NEXT: next_irq_set_o[irq_idx] = 1'b1;
                default:       irq_set_o[irq_idx]      = 1'b1;
              endcase
            end
            2'b01: begin
              // IRQ WAIT: set flag on first cycle and wait until it clears.
              if (!irq_wait_q) begin
                unique case (irq_mode)
                  IRQ_MODE_PREV: prev_irq_set_o[irq_idx] = 1'b1;
                  IRQ_MODE_NEXT: next_irq_set_o[irq_idx] = 1'b1;
                  default:       irq_set_o[irq_idx]      = 1'b1;
                endcase
                irq_wait_d = 1'b1;
                stalled    = 1'b1;
              end else if (irq_val) begin
                stalled    = 1'b1;
              end else begin
                irq_wait_d = 1'b0;
              end
            end
            2'b10: begin
              // IRQ CLEAR
              unique case (irq_mode)
                IRQ_MODE_PREV: prev_irq_clr_o[irq_idx] = 1'b1;
                IRQ_MODE_NEXT: next_irq_clr_o[irq_idx] = 1'b1;
                default:       irq_clr_o[irq_idx]      = 1'b1;
              endcase
            end
            default: begin end
          endcase
        end

        // ---------------------------------------------------------------------
        // SET
        // ---------------------------------------------------------------------
        OP_SET: begin
          unique case (set_dst_e'(cur_instr.arg1))
            SET_PINS: begin
              new_out_pins.val  = set_val_rot;
              new_out_pins.mask = set_mask;
              pin_wr_o.out_pins = new_out_pins;
              sticky_pins_d     = new_out_pins;
            end
            SET_X: x_d = {27'd0, cur_instr.arg2};
            SET_Y: y_d = {27'd0, cur_instr.arg2};
            SET_PINDIRS: begin
              new_out_dirs.val  = set_val_rot;
              new_out_dirs.mask = set_mask;
              pin_wr_o.out_dirs = new_out_dirs;
              sticky_dirs_d     = new_out_dirs;
            end
            default: begin end
          endcase
        end

        default: begin end
      endcase

      // -----------------------------------------------------------------------
      // Post-execution PC, delay, and stall bookkeeping
      // -----------------------------------------------------------------------
      if (stalled) begin
        stalled_d = 1'b1;
        if (run_forced) begin
          forced_stalled_d = 1'b1;
        end
      end else begin
        stalled_d = 1'b0;

        if (run_forced) begin
          // Forced instruction completed: clear forced state, ignore delay,
          // and only update PC if the forced instruction itself jumped.
          forced_valid_d   = 1'b0;
          forced_stalled_d = 1'b0;
          if (pc_override) begin
            pc_d = pc_target;
          end
        end else if (run_exec) begin
          // OUT/MOV EXEC instruction completed: clear exec_pending (unless this
          // executed instruction itself scheduled a chained EXEC), apply delay,
          // and only update PC if this executed instruction itself jumped.
          if (!exec_set) begin
            exec_pending_d = 1'b0;
            delay_d        = instr_delay;
          end
          if (pc_override) begin
            pc_d = pc_target;
          end
        end else begin
          // Normal instruction completed: apply delay and advance/wrap PC.
          if (!exec_set) begin
            delay_d = instr_delay;
          end
          if (pc_override) begin
            pc_d = pc_target;
          end else if (pc_q == cfg_i.exec.wrap_top) begin
            pc_d = cfg_i.exec.wrap_bottom;
          end else begin
            pc_d = pc_q + 5'd1;
          end
        end
      end
    end else if (!sm_restart_i && sm_enable_i && clk_en_i && (delay_q != 5'd0)) begin
      // Active delay cycle: count down towards 0.
      delay_d = delay_q - 5'd1;
    end

    // -------------------------------------------------------------------------
    // Background autopull: refill OSR whenever empty and TX FIFO has data.
    // Checks registered osr_cnt_q (OP_OUT already handles same-cycle post-OUT
    // refill), avoiding a combinational path from IMEM decode to tx_pop_o.
    // -------------------------------------------------------------------------
    if (!sm_restart_i && sm_enable_i && clk_en_i && cfg_i.shift.autopull &&
        !explicit_osr_write && (osr_cnt_q >= pull_thresh) && !tx_empty_i && !tx_pop_o) begin
      tx_pop_o  = 1'b1;
      osr_d     = tx_rdata_i;
      osr_cnt_d = 6'd0;
    end

    // -------------------------------------------------------------------------
    // Latch a new forced instruction from SMx_INSTR write
    // -------------------------------------------------------------------------
    if (force_we_i) begin
      forced_valid_d   = 1'b1;
      forced_instr_d   = force_instr_i;
      forced_stalled_d = 1'b0;
      stalled_d        = 1'b0;
      irq_wait_d       = 1'b0;
    end
  end

  // ---------------------------------------------------------------------------
  // State registers (async active-low reset + synchronous CTRL.SM_RESTART)
  // ---------------------------------------------------------------------------
  always_ff @(posedge clk_i or negedge rst_ni) begin : p_sm_seq
    if (!rst_ni) begin
      pc_q             <= 5'd0;
      x_q              <= 32'd0;
      y_q              <= 32'd0;
      isr_q            <= 32'd0;
      osr_q            <= 32'd0;
      isr_cnt_q        <= 6'd0;
      osr_cnt_q        <= 6'd32;  // OSR starts empty.
      delay_q          <= 5'd0;
      stalled_q        <= 1'b0;
      irq_wait_q       <= 1'b0;
      forced_valid_q   <= 1'b0;
      forced_instr_q   <= 16'd0;
      forced_stalled_q <= 1'b0;
      exec_pending_q   <= 1'b0;
      exec_instr_q     <= 16'd0;
      sticky_pins_q    <= '0;
      sticky_dirs_q    <= '0;
    end else if (sm_restart_i) begin
      // RP2350 CTRL.SM_RESTART: clears shift counters (OSR=empty, ISR=0), ISR,
      // delay, IRQ wait, stalled forced/exec instructions, and sticky outputs.
      // PC, X, Y, and OSR data are preserved.
      isr_q            <= 32'd0;
      isr_cnt_q        <= 6'd0;
      osr_cnt_q        <= 6'd32;
      delay_q          <= 5'd0;
      stalled_q        <= 1'b0;
      irq_wait_q       <= 1'b0;
      forced_valid_q   <= 1'b0;
      forced_stalled_q <= 1'b0;
      exec_pending_q   <= 1'b0;
      sticky_pins_q    <= '0;
      sticky_dirs_q    <= '0;
    end else begin
      pc_q             <= pc_d;
      x_q              <= x_d;
      y_q              <= y_d;
      isr_q            <= isr_d;
      osr_q            <= osr_d;
      isr_cnt_q        <= isr_cnt_d;
      osr_cnt_q        <= osr_cnt_d;
      delay_q          <= delay_d;
      stalled_q        <= stalled_d;
      irq_wait_q       <= irq_wait_d;
      forced_valid_q   <= forced_valid_d;
      forced_instr_q   <= forced_instr_d;
      forced_stalled_q <= forced_stalled_d;
      exec_pending_q   <= exec_pending_d;
      exec_instr_q     <= exec_instr_d;
      sticky_pins_q    <= sticky_pins_d;
      sticky_dirs_q    <= sticky_dirs_d;
    end
  end

endmodule : pio_sm
