// SPDX-License-Identifier: MIT
// Copyright (c) Mohamed AARAB
//
/// @file ahb5_pio_reg_top.sv
/// @brief Starter CSR register bank matching csr/ahb5_pio.rdl.
/// @details Uses the internal protocol-agnostic `reg_req_t` / `reg_rsp_t` bus.
///          Run `make csr` to generate PeakRDL artifacts (C headers, docs,
///          PeakRDL regblock SV, and Python cocotb regmodel) under csr/generated/.

module ahb5_pio_reg_top
  import ahb5_pio_pkg::*;
#(
    parameter int unsigned ADDR_W = ahb5_pio_pkg::CFG_ADDR_W,
    parameter int unsigned DATA_W = ahb5_pio_pkg::CFG_DATA_W,
    parameter int unsigned STRB_W = DATA_W / 8
) (
    input  logic              clk_i,
    input  logic              rst_ni,

    // Protocol-agnostic register bus
    input  reg_req_t          reg_req_i,
    output reg_rsp_t          reg_rsp_o,

    // Hardware CSR ports -> core
    output logic              ctrl_enable_o,
    output logic              ctrl_sw_rst_o,
    output logic [DATA_W-1:0] scratch_o,
    output logic              irq_en_o,
    output logic              irq_clr_o,

    // Hardware CSR ports <- core
    input  logic              status_busy_i,
    input  logic              irq_stat_i,
    input  logic [15:0]       tick_count_i
);

  localparam int unsigned WORD_LSB = $clog2(STRB_W);

  logic              ctrl_enable_q;
  logic              ctrl_sw_rst_d;
  logic [DATA_W-1:0] scratch_q;
  logic              irq_en_q;
  logic              irq_clr_d;

  // Aligned register word offset
  logic [ADDR_W-1:0] aligned_addr;
  assign aligned_addr = {reg_req_i.addr[ADDR_W-1:WORD_LSB], {WORD_LSB{1'b0}}};


  // Write decode & combinational read mux
  logic addr_hit;
  logic write_err;

  always_comb begin : p_csr_comb
    reg_rsp_o.ready = 1'b1;
    reg_rsp_o.rdata = '0;
    reg_rsp_o.error = 1'b0;
    addr_hit        = 1'b1;
    write_err       = 1'b0;
    ctrl_sw_rst_d   = 1'b0;
    irq_clr_d       = 1'b0;

    unique case (aligned_addr)
      REG_ID_OFF: begin
        reg_rsp_o.rdata = IP_ID_VALUE;
        write_err       = reg_req_i.valid && reg_req_i.write;
      end
      REG_VERSION_OFF: begin
        reg_rsp_o.rdata = IP_VERSION_VALUE;
        write_err       = reg_req_i.valid && reg_req_i.write;
      end
      REG_CTRL_OFF: begin
        reg_rsp_o.rdata    = '0;
        reg_rsp_o.rdata[0] = ctrl_enable_q;
        if (reg_req_i.valid && reg_req_i.write && reg_req_i.wstrb[0]) begin
          ctrl_sw_rst_d = reg_req_i.wdata[1];
        end
      end
      REG_STATUS_OFF: begin
        reg_rsp_o.rdata        = '0;
        reg_rsp_o.rdata[0]     = status_busy_i;
        reg_rsp_o.rdata[31:16] = tick_count_i;
        write_err              = reg_req_i.valid && reg_req_i.write;
      end
      REG_SCRATCH_OFF: begin
        reg_rsp_o.rdata = scratch_q;
      end
      REG_IRQ_EN_OFF: begin
        reg_rsp_o.rdata    = '0;
        reg_rsp_o.rdata[0] = irq_en_q;
      end
      REG_IRQ_STAT_OFF: begin
        reg_rsp_o.rdata    = '0;
        reg_rsp_o.rdata[0] = irq_stat_i;
        if (reg_req_i.valid && reg_req_i.write && reg_req_i.wstrb[0]) begin
          irq_clr_d = reg_req_i.wdata[0];
        end
      end
      default: begin
        addr_hit        = 1'b0;
        reg_rsp_o.rdata = '0;
      end
    endcase

    if (reg_req_i.valid && (!addr_hit || write_err)) begin
      reg_rsp_o.error = 1'b1;
    end
  end

  // Register storage with byte-strobe masking
  always_ff @(posedge clk_i or negedge rst_ni) begin : p_csr_seq
    if (!rst_ni) begin
      ctrl_enable_q <= 1'b0;
      scratch_q     <= '0;
      irq_en_q      <= 1'b0;
    end else if (reg_req_i.valid && reg_req_i.write && addr_hit && !write_err) begin
      unique case (aligned_addr)
        REG_CTRL_OFF: begin
          if (reg_req_i.wstrb[0]) begin
            ctrl_enable_q <= reg_req_i.wdata[0];
          end
        end
        REG_SCRATCH_OFF: begin
          for (int unsigned b = 0; b < STRB_W; b++) begin
            if (reg_req_i.wstrb[b]) begin
              scratch_q[b*8+:8] <= reg_req_i.wdata[b*8+:8];
            end
          end
        end
        REG_IRQ_EN_OFF: begin
          if (reg_req_i.wstrb[0]) begin
            irq_en_q <= reg_req_i.wdata[0];
          end
        end
        default: begin
          // Read-only or W1C/pulse registers handled above
        end
      endcase
    end
  end

  assign ctrl_enable_o = ctrl_enable_q;
  assign ctrl_sw_rst_o = ctrl_sw_rst_d;
  assign scratch_o     = scratch_q;
  assign irq_en_o      = irq_en_q;
  assign irq_clr_o     = irq_clr_d;

endmodule : ahb5_pio_reg_top
