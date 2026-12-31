// SPDX-License-Identifier: Apache-2.0 WITH SHL-2.1
// Copyright (c) Mohamed AARAB
//
/// @file pio_pkg.sv
/// @brief Shared parameters, types and helper functions for the PIO IP.
/// @details The PIO is modelled after the RP2350 PIO block ("PIO version 1").
///          Everything that more than one module needs lives here: the
///          internal bus/register types, the instruction encoding and the
///          per-state-machine configuration records.
///
///          VHDL analogy: this file is the equivalent of a VHDL package. Other
///          files `import pio_pkg::*;` the same way you would write
///          `use work.pio_pkg.all;`.

package pio_pkg;

  // ---------------------------------------------------------------------------
  // Block configuration (fixed by the RP2350 register map)
  // ---------------------------------------------------------------------------
  localparam int unsigned NUM_SM     = 4;               ///< State machines per PIO block.
  localparam int unsigned IMEM_DEPTH = 32;              ///< Instruction memory slots.
  localparam int unsigned FIFO_DEPTH = 4;               ///< Words per TX/RX FIFO (x2 when joined).
  localparam int unsigned NUM_GPIO   = 32;              ///< GPIOs visible to one PIO block.
  localparam int unsigned NUM_IRQ    = 8;               ///< State machine IRQ flags.

  /// Byte address width of the CSR window (registers occupy 0x000..0x187).
  localparam int unsigned CSR_ADDR_W = 12;
  /// Byte address width of the full PIO peripheral window (incl. +0x1000..+0x3000 aliases).
  localparam int unsigned BUS_ADDR_W = CSR_ADDR_W + 2;
  /// Bus data width. PIO is a 32-bit machine, so this is not a free parameter.
  localparam int unsigned CFG_DATA_W = 32;
  /// Byte write strobe width.
  localparam int unsigned BUS_STRB_W = CFG_DATA_W / 8;

  // ---------------------------------------------------------------------------
  // Protocol-agnostic peripheral bus (between any bus adapter and pio_subsys)
  // ---------------------------------------------------------------------------
  // A request is a single-cycle pulse (`valid`) when not stalled. The responder
  // answers with a single-cycle `ack`, either in the same cycle or later. Side
  // effects (FIFO pops, write pulses) therefore happen exactly once per bus
  // transfer, regardless of wait states on the external host bus.

  /// Peripheral bus request (from bus adapter into `pio_subsys` / `pio_atomic_if`).
  typedef struct packed {
    logic                  valid;  ///< One-cycle request strobe.
    logic                  write;  ///< 1 = write, 0 = read.
    logic [BUS_ADDR_W-1:0] addr;   ///< Byte address: [13:12] alias, [11:0] CSR offset.
    logic [CFG_DATA_W-1:0] wdata;  ///< Write data.
    logic [BUS_STRB_W-1:0] wstrb;  ///< Byte write strobes (ignored on reads).
  } pio_bus_req_t;

  /// Peripheral bus response (from `pio_subsys` / `pio_atomic_if` to bus adapter).
  typedef struct packed {
    logic                  ack;    ///< One-cycle completion strobe.
    logic [CFG_DATA_W-1:0] rdata;  ///< Read data, valid with `ack`.
    logic                  error;  ///< Error flag, valid with `ack`.
    logic                  stall;  ///< Responder cannot accept `valid` this cycle.
  } pio_bus_rsp_t;

  // ---------------------------------------------------------------------------
  // Internal CSR register bus (between `pio_atomic_if` and PeakRDL `pio_csr`)
  // ---------------------------------------------------------------------------

  /// Register bus request.
  typedef struct packed {
    logic                  valid;  ///< One-cycle request strobe.
    logic                  write;  ///< 1 = write, 0 = read.
    logic [CSR_ADDR_W-1:0] addr;   ///< Byte address (word aligned).
    logic [CFG_DATA_W-1:0] wdata;  ///< Write data.
    logic [CFG_DATA_W-1:0] wbiten; ///< Per-bit write enable (atomic aliases).
  } reg_req_t;

  /// Register bus response.
  typedef struct packed {
    logic                  ack;    ///< One-cycle completion strobe.
    logic [CFG_DATA_W-1:0] rdata;  ///< Read data, valid with `ack`.
    logic                  error;  ///< Error flag, valid with `ack`.
    logic                  stall;  ///< Responder cannot accept `valid` this cycle.
  } reg_rsp_t;

  /// RP2xxx atomic register aliases, selected by address bits [13:12].
  typedef enum logic [1:0] {
    ALIAS_NORMAL = 2'b00,  ///< Plain write.
    ALIAS_XOR    = 2'b01,  ///< reg ^= wdata  (read-modify-write).
    ALIAS_SET    = 2'b10,  ///< reg |= wdata  (bit-masked write of ones).
    ALIAS_CLR    = 2'b11   ///< reg &= ~wdata (bit-masked write of zeros).
  } alias_e;

  // ---------------------------------------------------------------------------
  // Instruction encoding
  // ---------------------------------------------------------------------------
  //   15  13 12      8 7    5 4      0
  //  +------+---------+------+--------+
  //  |opcode| dly/side| arg1 |  arg2  |
  //  +------+---------+------+--------+

  typedef enum logic [2:0] {
    OP_JMP      = 3'b000,
    OP_WAIT     = 3'b001,
    OP_IN       = 3'b010,
    OP_OUT      = 3'b011,
    OP_PUSHPULL = 3'b100,  ///< PUSH, PULL, and (v1) MOV to/from RX FIFO entries.
    OP_MOV      = 3'b101,
    OP_IRQ      = 3'b110,
    OP_SET      = 3'b111
  } pio_op_e;

  /// Decoded instruction fields. A packed struct is just a 16-bit vector with
  /// named slices, so `instr_t'(imem_word)` costs no logic at all.
  typedef struct packed {
    pio_op_e    op;
    logic [4:0] delay_side;
    logic [2:0] arg1;
    logic [4:0] arg2;
  } instr_t;

  /// JMP conditions (arg1).
  typedef enum logic [2:0] {
    JMP_ALWAYS   = 3'd0,
    JMP_X_ZERO   = 3'd1,  ///< !X
    JMP_X_DEC    = 3'd2,  ///< X-- (taken if X != 0, before the decrement)
    JMP_Y_ZERO   = 3'd3,  ///< !Y
    JMP_Y_DEC    = 3'd4,  ///< Y--
    JMP_X_NE_Y   = 3'd5,  ///< X != Y
    JMP_PIN      = 3'd6,  ///< EXECCTRL.JMP_PIN is high
    JMP_OSR_NEMP = 3'd7   ///< !OSRE (output shift count < PULL_THRESH)
  } jmp_cond_e;

  /// WAIT sources (arg1[1:0]); arg1[2] is the polarity.
  typedef enum logic [1:0] {
    WAIT_GPIO   = 2'd0,
    WAIT_PIN    = 2'd1,
    WAIT_IRQ    = 2'd2,
    WAIT_JMPPIN = 2'd3   ///< v1 only
  } wait_src_e;

  /// IN sources (arg1).
  typedef enum logic [2:0] {
    IN_PINS = 3'd0,
    IN_X    = 3'd1,
    IN_Y    = 3'd2,
    IN_NULL = 3'd3,
    IN_RSV4 = 3'd4,
    IN_RSV5 = 3'd5,
    IN_ISR  = 3'd6,
    IN_OSR  = 3'd7
  } in_src_e;

  /// OUT destinations (arg1).
  typedef enum logic [2:0] {
    OUT_PINS    = 3'd0,
    OUT_X       = 3'd1,
    OUT_Y       = 3'd2,
    OUT_NULL    = 3'd3,
    OUT_PINDIRS = 3'd4,
    OUT_PC      = 3'd5,
    OUT_ISR     = 3'd6,
    OUT_EXEC    = 3'd7
  } out_dst_e;

  /// MOV destinations (arg1).
  typedef enum logic [2:0] {
    MOVD_PINS    = 3'd0,
    MOVD_X       = 3'd1,
    MOVD_Y       = 3'd2,
    MOVD_PINDIRS = 3'd3,  ///< v1 only
    MOVD_EXEC    = 3'd4,
    MOVD_PC      = 3'd5,
    MOVD_ISR     = 3'd6,
    MOVD_OSR     = 3'd7
  } mov_dst_e;

  /// MOV sources (arg2[2:0]).
  typedef enum logic [2:0] {
    MOVS_PINS   = 3'd0,
    MOVS_X      = 3'd1,
    MOVS_Y      = 3'd2,
    MOVS_NULL   = 3'd3,
    MOVS_RSV4   = 3'd4,
    MOVS_STATUS = 3'd5,
    MOVS_ISR    = 3'd6,
    MOVS_OSR    = 3'd7
  } mov_src_e;

  /// MOV operations (arg2[4:3]).
  typedef enum logic [1:0] {
    MOVOP_NONE    = 2'd0,
    MOVOP_INVERT  = 2'd1,
    MOVOP_REVERSE = 2'd2,
    MOVOP_RSV     = 2'd3
  } mov_op_e;

  /// SET destinations (arg1).
  typedef enum logic [2:0] {
    SET_PINS    = 3'd0,
    SET_X       = 3'd1,
    SET_Y       = 3'd2,
    SET_PINDIRS = 3'd4
  } set_dst_e;

  /// IRQ / WAIT IRQ index addressing modes (arg2[4:3], v1).
  typedef enum logic [1:0] {
    IRQ_MODE_THIS = 2'd0,  ///< Flag in this PIO block.
    IRQ_MODE_PREV = 2'd1,  ///< Flag in the next lower-numbered PIO block.
    IRQ_MODE_REL  = 2'd2,  ///< Flag ((idx + sm_id) mod 4) | (idx & 4).
    IRQ_MODE_NEXT = 2'd3   ///< Flag in the next higher-numbered PIO block.
  } irq_mode_e;

  /// EXECCTRL.STATUS_SEL values.
  typedef enum logic [1:0] {
    STATUS_TXLEVEL = 2'd0,
    STATUS_RXLEVEL = 2'd1,
    STATUS_IRQ     = 2'd2,
    STATUS_RSV     = 2'd3
  } status_sel_e;

  // ---------------------------------------------------------------------------
  // Per state machine configuration (mirrors SMx_* registers)
  // ---------------------------------------------------------------------------

  typedef struct packed {
    logic [15:0] div_int;   ///< 0 = 65536
    logic [7:0]  div_frac;
  } pio_clkdiv_t;

  typedef struct packed {
    logic        side_en;
    logic        side_pindir;
    logic [4:0]  jmp_pin;
    logic [4:0]  out_en_sel;
    logic        inline_out_en;
    logic        out_sticky;
    logic [4:0]  wrap_top;
    logic [4:0]  wrap_bottom;
    status_sel_e status_sel;
    logic [4:0]  status_n;
  } pio_execctrl_t;

  typedef struct packed {
    logic       fjoin_rx;
    logic       fjoin_tx;
    logic [4:0] pull_thresh;  ///< 0 = 32
    logic [4:0] push_thresh;  ///< 0 = 32
    logic       out_shiftdir; ///< 1 = right
    logic       in_shiftdir;  ///< 1 = right
    logic       autopull;
    logic       autopush;
    logic       fjoin_rx_put;
    logic       fjoin_rx_get;
    logic [4:0] in_count;     ///< 0 = 32
  } pio_shiftctrl_t;

  typedef struct packed {
    logic [2:0] sideset_count;
    logic [2:0] set_count;
    logic [5:0] out_count;
    logic [4:0] in_base;
    logic [4:0] sideset_base;
    logic [4:0] set_base;
    logic [4:0] out_base;
  } pio_pinctrl_t;

  /// Complete static configuration of one state machine.
  typedef struct packed {
    pio_clkdiv_t    clkdiv;
    pio_execctrl_t  exec;
    pio_shiftctrl_t shift;
    pio_pinctrl_t   pin;
  } pio_sm_cfg_t;

  /// A masked write to the 32 pad outputs (or output enables).
  typedef struct packed {
    logic [NUM_GPIO-1:0] val;
    logic [NUM_GPIO-1:0] mask;
  } pin_wr_t;

  /// All pin writes produced by one state machine in one cycle.
  typedef struct packed {
    pin_wr_t out_pins;   ///< OUT/SET/MOV to PINS (or the sticky replay).
    pin_wr_t out_dirs;   ///< OUT/SET/MOV to PINDIRS (or the sticky replay).
    pin_wr_t side_pins;  ///< Side-set to pins (higher priority than OUT/SET).
    pin_wr_t side_dirs;  ///< Side-set to pindirs.
  } sm_pin_wr_t;

  // ---------------------------------------------------------------------------
  // Helper functions
  // ---------------------------------------------------------------------------
  // `function automatic` gives each call its own variables (like a VHDL
  // function). Functions are purely combinational when used in always_comb.

  /// Mask with the `n` LSBs set. n = 0..32.
  function automatic logic [31:0] lsb_mask(input logic [5:0] n);
    // Shifting by >= the operand width yields 0 in SystemVerilog, so n = 32
    // gives ~0 = all ones without a special case.
    return ~(32'hFFFF_FFFF << n);
  endfunction

  /// Rotate left by `s` (0..31): pin mapping wraps modulo 32.
  function automatic logic [31:0] rotl32(input logic [31:0] v, input logic [4:0] s);
    return (v << s) | (v >> (6'd32 - {1'b0, s}));
  endfunction

  /// Rotate right by `s` (0..31).
  function automatic logic [31:0] rotr32(input logic [31:0] v, input logic [4:0] s);
    return (v >> s) | (v << (6'd32 - {1'b0, s}));
  endfunction

  /// Bit reversal using the SystemVerilog streaming operator.
  function automatic logic [31:0] bitrev32(input logic [31:0] v);
    return {<<{v}};
  endfunction

  /// Decode a 5-bit count field where 0 encodes 32.
  function automatic logic [5:0] count32(input logic [4:0] f);
    return (f == 5'd0) ? 6'd32 : {1'b0, f};
  endfunction

endpackage : pio_pkg
