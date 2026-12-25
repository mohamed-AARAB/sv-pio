// SPDX-License-Identifier: MIT
// Copyright (c) Mohamed AARAB
//
/// @file ahb5_pio_pkg.sv
/// @brief Package definitions, parameters, and internal register bus types for ahb5_pio.
/// @details AHB5 pio peripheral IP block for FPGA and ASIC

package ahb5_pio_pkg;

  /// Peripheral address bus width (bits).
  localparam int unsigned                  CFG_ADDR_W       = 12;

  /// Peripheral data bus width (bits).
  localparam int unsigned                  CFG_DATA_W       = 32;

  /// Byte write strobe width (bytes).
  localparam int unsigned                  CFG_STRB_W       = CFG_DATA_W / 8;

  /// Fixed IP identification value (ASCII-inspired tag).
  localparam logic        [          31:0] IP_ID_VALUE      = 32'h5649_5001;

  /// Semantic version packed as {major[7:0], minor[7:0], patch[15:0]}.
  localparam logic        [          31:0] IP_VERSION_VALUE = 32'h0001_0000;

  /// Register map byte offsets (aligned to 4-byte boundary for 32b, 8-byte for 64b).
  localparam int unsigned                  REG_STRIDE       = CFG_STRB_W;
  localparam logic        [CFG_ADDR_W-1:0] REG_ID_OFF       = CFG_ADDR_W'(0 * REG_STRIDE);
  localparam logic        [CFG_ADDR_W-1:0] REG_VERSION_OFF  = CFG_ADDR_W'(1 * REG_STRIDE);
  localparam logic        [CFG_ADDR_W-1:0] REG_CTRL_OFF     = CFG_ADDR_W'(2 * REG_STRIDE);
  localparam logic        [CFG_ADDR_W-1:0] REG_STATUS_OFF   = CFG_ADDR_W'(3 * REG_STRIDE);
  localparam logic        [CFG_ADDR_W-1:0] REG_SCRATCH_OFF  = CFG_ADDR_W'(4 * REG_STRIDE);
  localparam logic        [CFG_ADDR_W-1:0] REG_IRQ_EN_OFF   = CFG_ADDR_W'(5 * REG_STRIDE);
  localparam logic        [CFG_ADDR_W-1:0] REG_IRQ_STAT_OFF = CFG_ADDR_W'(6 * REG_STRIDE);

  /// Protocol-agnostic internal register/peripheral request channel.
  /// Decouples ahb5_pio_core and ahb5_pio_reg_top from the external host bus.
  typedef struct packed {
    logic                  valid;
    logic                  write;
    logic [CFG_ADDR_W-1:0] addr;
    logic [CFG_DATA_W-1:0] wdata;
    logic [CFG_STRB_W-1:0] wstrb;
  } reg_req_t;

  /// Protocol-agnostic internal register/peripheral response channel.
  typedef struct packed {
    logic                  ready;
    logic [CFG_DATA_W-1:0] rdata;
    logic                  error;
  } reg_rsp_t;

endpackage : ahb5_pio_pkg
