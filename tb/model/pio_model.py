"""Cycle-accurate RP2350 PIO reference model and instruction encoder.

Used by the cocotb testbench to:
  1. Encode RP2350 ("PIO version 1") instructions cleanly in Python without
     requiring external binaries at test time (exact match to pico-sdk
     `pio_instructions.h` and `pioasm` v1).
  2. Run cycle-exact differential comparisons against `ahb5_pio_top`.
"""

from __future__ import annotations

from dataclasses import dataclass, field


# -----------------------------------------------------------------------------
# RP2350 PIO Register Map Offsets (matches csr/ahb5_pio.rdl & pico-sdk pio.h)
# -----------------------------------------------------------------------------
ALIAS_NORMAL = 0x0000
ALIAS_XOR    = 0x1000
ALIAS_SET    = 0x2000
ALIAS_CLR    = 0x3000

REG_CTRL              = 0x000
REG_FSTAT             = 0x004
REG_FDEBUG            = 0x008
REG_FLEVEL            = 0x00C
REG_TXF0              = 0x010
REG_RXF0              = 0x020
REG_IRQ               = 0x030
REG_IRQ_FORCE         = 0x034
REG_INPUT_SYNC_BYPASS = 0x038
REG_DBG_PADOUT        = 0x03C
REG_DBG_PADOE         = 0x040
REG_DBG_CFGINFO       = 0x044
REG_INSTR_MEM0        = 0x048
REG_SM0_BASE          = 0x0C8
REG_SM_STRIDE         = 0x018
REG_RXF0_PUTGET0      = 0x128
REG_GPIOBASE          = 0x168
REG_INTR              = 0x16C
REG_IRQ0_INTE         = 0x170
REG_IRQ0_INTF         = 0x174
REG_IRQ0_INTS         = 0x178
REG_IRQ1_INTE         = 0x17C
REG_IRQ1_INTF         = 0x180
REG_IRQ1_INTS         = 0x184


def reg_sm(sm: int, off: int) -> int:
    return REG_SM0_BASE + sm * REG_SM_STRIDE + off


SM_OFF_CLKDIV    = 0x00
SM_OFF_EXECCTRL  = 0x04
SM_OFF_SHIFTCTRL = 0x08
SM_OFF_ADDR      = 0x0C
SM_OFF_INSTR     = 0x10
SM_OFF_PINCTRL   = 0x14


# -----------------------------------------------------------------------------
# RP2350 PIO Instruction Encoders (v0 + v1)
# -----------------------------------------------------------------------------
def _with_delay_side(
    base: int,
    delay: int = 0,
    side: int | None = None,
    side_bits: int = 0,
    side_opt: bool = False,
) -> int:
    total_ss = side_bits + (1 if side_opt else 0)
    dly_bits = 5 - total_ss
    assert 0 <= delay < (1 << dly_bits), f"delay {delay} out of range for {dly_bits} bits"
    ds = delay
    if side is not None:
        assert side_bits > 0
        assert 0 <= side < (1 << side_bits)
        ds |= side << dly_bits
        if side_opt:
            ds |= 0x10
    return base | ((ds & 0x1F) << 8)


def enc_jmp(cond: int, addr: int, **kw) -> int:
    return _with_delay_side((0 << 13) | ((cond & 7) << 5) | (addr & 0x1F), **kw)


def enc_wait(pol: int, src: int, idx: int, irq_mode: int = 0, **kw) -> int:
    arg1 = ((pol & 1) << 2) | (src & 3)
    arg2 = (idx & 0x1F) if src != 2 else (((irq_mode & 3) << 3) | (idx & 7))
    return _with_delay_side((1 << 13) | (arg1 << 5) | arg2, **kw)


def enc_in(src: int, count: int, **kw) -> int:
    assert 1 <= count <= 32
    return _with_delay_side((2 << 13) | ((src & 7) << 5) | (count & 0x1F), **kw)


def enc_out(dst: int, count: int, **kw) -> int:
    assert 1 <= count <= 32
    return _with_delay_side((3 << 13) | ((dst & 7) << 5) | (count & 0x1F), **kw)


def enc_push(if_full: bool = False, block: bool = True, **kw) -> int:
    arg1 = (2 if if_full else 0) | (1 if block else 0)
    return _with_delay_side((4 << 13) | (arg1 << 5), **kw)


def enc_pull(if_empty: bool = False, block: bool = True, **kw) -> int:
    arg1 = 4 | (2 if if_empty else 0) | (1 if block else 0)
    return _with_delay_side((4 << 13) | (arg1 << 5), **kw)


def enc_mov_rxfifo_put(index: int | None = None, **kw) -> int:
    """RP2350 v1: MOV rxfifo[y], ISR (index=None) or MOV rxfifo[imm], ISR."""
    arg2 = 0x10 if index is None else (0x18 | (index & 7))
    return _with_delay_side((4 << 13) | arg2, **kw)


def enc_mov_rxfifo_get(index: int | None = None, **kw) -> int:
    """RP2350 v1: MOV OSR, rxfifo[y] (index=None) or MOV OSR, rxfifo[imm]."""
    arg2 = 0x10 if index is None else (0x18 | (index & 7))
    return _with_delay_side((4 << 13) | (4 << 5) | arg2, **kw)


def enc_mov(dst: int, src: int, op: int = 0, **kw) -> int:
    arg2 = ((op & 3) << 3) | (src & 7)
    return _with_delay_side((5 << 13) | ((dst & 7) << 5) | arg2, **kw)


def enc_irq(mode_op: int, idx: int, irq_mode: int = 0, **kw) -> int:
    """mode_op: 0=SET, 1=WAIT, 2=CLEAR; irq_mode: 0=THIS, 1=PREV, 2=REL, 3=NEXT."""
    arg2 = ((irq_mode & 3) << 3) | (idx & 7)
    return _with_delay_side((6 << 13) | ((mode_op & 3) << 5) | arg2, **kw)


def enc_set(dst: int, val: int, **kw) -> int:
    return _with_delay_side((7 << 13) | ((dst & 7) << 5) | (val & 0x1F), **kw)


def enc_nop(**kw) -> int:
    """Standard PIO NOP is `MOV Y, Y`."""
    return enc_mov(2, 2, 0, **kw)


# -----------------------------------------------------------------------------
# Bit helpers
# -----------------------------------------------------------------------------
def _lsb_mask(n: int) -> int:
    return 0xFFFF_FFFF if n >= 32 else ((1 << n) - 1)


def _rotl32(v: int, s: int) -> int:
    s &= 31
    v &= 0xFFFF_FFFF
    return ((v << s) | (v >> (32 - s))) & 0xFFFF_FFFF if s else v


def _rotr32(v: int, s: int) -> int:
    s &= 31
    v &= 0xFFFF_FFFF
    return ((v >> s) | (v << (32 - s))) & 0xFFFF_FFFF if s else v


def _bitrev32(v: int) -> int:
    return int(f"{v & 0xFFFF_FFFF:032b}"[::-1], 2)


# -----------------------------------------------------------------------------
# Cycle-Accurate Single-SM Reference Model (for lockstep verification)
# -----------------------------------------------------------------------------
@dataclass
class PioSmModel:
    """Cycle-accurate model of one RP2350 PIO state machine + divider + FIFOs."""

    sm_id: int = 0
    # Config
    div_int: int = 1
    div_frac: int = 0
    side_en: bool = False
    side_pindir: bool = False
    jmp_pin: int = 0
    wrap_top: int = 31
    wrap_bottom: int = 0
    out_shiftdir: int = 1
    in_shiftdir: int = 1
    autopull: bool = False
    autopush: bool = False
    pull_thresh: int = 0
    push_thresh: int = 0
    in_count: int = 0
    sideset_count: int = 0
    set_count: int = 5
    out_count: int = 0
    in_base: int = 0
    sideset_base: int = 0
    set_base: int = 0
    out_base: int = 0

    # State
    pc: int = 0
    x: int = 0
    y: int = 0
    isr: int = 0
    osr: int = 0
    isr_cnt: int = 0
    osr_cnt: int = 32
    delay: int = 0
    stalled: bool = False
    int_cnt: int = 0
    frac_acc: int = 0
    tx_fifo: list[int] = field(default_factory=list)
    rx_fifo: list[int] = field(default_factory=list)
    pad_out: int = 0
    pad_oe: int = 0

    def restart_clkdiv(self) -> None:
        self.int_cnt = 0
        self.frac_acc = 0

    def step(self, imem: list[int], enabled: bool, gpio_in: int = 0) -> tuple[int, int]:
        """Advance one system clock cycle; return updated (pad_out, pad_oe)."""
        clk_en = self.int_cnt == 0
        if clk_en:
            frac_sum = self.frac_acc + self.div_frac
            carry = frac_sum >> 8
            self.frac_acc = frac_sum & 0xFF
            self.int_cnt = ((self.div_int - 1) & 0xFFFF) + carry
        else:
            self.int_cnt -= 1

        if not (enabled and clk_en):
            return self.pad_out, self.pad_oe

        pull_th = 32 if self.pull_thresh == 0 else self.pull_thresh
        push_th = 32 if self.push_thresh == 0 else self.push_thresh
        explicit_osr = False
        tx_popped = False

        out_pins = (0, 0)
        out_dirs = (0, 0)
        side_pins = (0, 0)
        side_dirs = (0, 0)

        if self.delay > 0:
            self.delay -= 1
        else:
            instr = imem[self.pc]
            op = (instr >> 13) & 7
            ds = (instr >> 8) & 0x1F
            arg1 = (instr >> 5) & 7
            arg2 = instr & 0x1F

            ss_cnt = min(self.sideset_count, 5)
            dly_bits = 5 - ss_cnt
            ss_data_bits = max(ss_cnt - 1, 0) if self.side_en else ss_cnt
            instr_delay = ds & _lsb_mask(dly_bits)
            ss_active = (ss_data_bits > 0) and ((not self.side_en) or bool(ds & 0x10))
            ss_data = (ds >> dly_bits) & _lsb_mask(ss_data_bits)

            if ss_active and not self.stalled:
                smask = _rotl32(_lsb_mask(ss_data_bits), self.sideset_base)
                sval = _rotl32(ss_data, self.sideset_base)
                if self.side_pindir:
                    side_dirs = (sval, smask)
                else:
                    side_pins = (sval, smask)

            stalled = False
            pc_override = False
            pc_target = 0
            bit_cnt = 32 if arg2 == 0 else arg2

            if op == 0:  # JMP
                if arg1 == 0:
                    taken = True
                elif arg1 == 1:
                    taken = self.x == 0
                elif arg1 == 2:
                    taken = self.x != 0
                    self.x = (self.x - 1) & 0xFFFF_FFFF
                elif arg1 == 3:
                    taken = self.y == 0
                elif arg1 == 4:
                    taken = self.y != 0
                    self.y = (self.y - 1) & 0xFFFF_FFFF
                elif arg1 == 5:
                    taken = self.x != self.y
                elif arg1 == 6:
                    taken = bool((gpio_in >> self.jmp_pin) & 1)
                else:
                    taken = self.osr_cnt < pull_th
                if taken:
                    pc_override = True
                    pc_target = arg2
            elif op == 2:  # IN
                in_cnt = 32 if self.in_count == 0 else self.in_count
                pins_m = _rotr32(gpio_in, self.in_base) & _lsb_mask(in_cnt)
                src = [pins_m, self.x, self.y, 0, 0, 0, self.isr, self.osr][arg1]
                bits = src & _lsb_mask(bit_cnt)
                if self.in_shiftdir:
                    isr_new = ((self.isr >> bit_cnt) | (bits << (32 - bit_cnt))) & 0xFFFF_FFFF
                else:
                    isr_new = ((self.isr << bit_cnt) | bits) & 0xFFFF_FFFF
                cnt_new = min(self.isr_cnt + bit_cnt, 32)
                if self.autopush and cnt_new >= push_th:
                    if len(self.rx_fifo) >= 4:
                        stalled = True
                    else:
                        self.rx_fifo.append(isr_new)
                        self.isr = 0
                        self.isr_cnt = 0
                else:
                    self.isr = isr_new
                    self.isr_cnt = cnt_new
            elif op == 3:  # OUT
                if self.autopull and self.osr_cnt >= pull_th:
                    stalled = True
                    if self.tx_fifo:
                        self.osr = self.tx_fifo.pop(0)
                        self.osr_cnt = 0
                        explicit_osr = True
                        tx_popped = True
                else:
                    if self.out_shiftdir:
                        odata = self.osr & _lsb_mask(bit_cnt)
                        osr_new = (self.osr >> bit_cnt) if bit_cnt < 32 else 0
                    else:
                        odata = self.osr >> (32 - bit_cnt)
                        osr_new = ((self.osr << bit_cnt) & 0xFFFF_FFFF) if bit_cnt < 32 else 0
                    cnt_new = min(self.osr_cnt + bit_cnt, 32)
                    if self.autopull and cnt_new >= pull_th and self.tx_fifo:
                        self.osr = self.tx_fifo.pop(0)
                        self.osr_cnt = 0
                        explicit_osr = True
                        tx_popped = True
                    else:
                        self.osr = osr_new
                        self.osr_cnt = cnt_new

                    if arg1 == 0:
                        out_pins = (
                            _rotl32(odata, self.out_base),
                            _rotl32(_lsb_mask(self.out_count), self.out_base),
                        )
                    elif arg1 == 1:
                        self.x = odata
                    elif arg1 == 2:
                        self.y = odata
                    elif arg1 == 4:
                        out_dirs = (
                            _rotl32(odata, self.out_base),
                            _rotl32(_lsb_mask(self.out_count), self.out_base),
                        )
                    elif arg1 == 5:
                        pc_override = True
                        pc_target = odata & 0x1F
                    elif arg1 == 6:
                        self.isr = odata
                        self.isr_cnt = bit_cnt
            elif op == 4:  # PUSH / PULL
                if not (arg1 & 4):  # PUSH
                    if (arg1 & 2) and self.isr_cnt < push_th:
                        pass
                    elif len(self.rx_fifo) >= 4:
                        if arg1 & 1:
                            stalled = True
                        else:
                            self.isr = 0
                            self.isr_cnt = 0
                    else:
                        self.rx_fifo.append(self.isr)
                        self.isr = 0
                        self.isr_cnt = 0
                else:  # PULL
                    if (arg1 & 2) and self.osr_cnt < pull_th:
                        pass
                    elif not self.tx_fifo:
                        if arg1 & 1:
                            stalled = True
                        else:
                            self.osr = self.x
                            self.osr_cnt = 0
                            explicit_osr = True
                    else:
                        self.osr = self.tx_fifo.pop(0)
                        self.osr_cnt = 0
                        explicit_osr = True
                        tx_popped = True
            elif op == 5:  # MOV
                in_cnt = 32 if self.in_count == 0 else self.in_count
                pins_m = _rotr32(gpio_in, self.in_base) & _lsb_mask(in_cnt)
                src = [pins_m, self.x, self.y, 0, 0, 0, self.isr, self.osr][arg2 & 7]
                mop = (arg2 >> 3) & 3
                val = (~src & 0xFFFF_FFFF) if mop == 1 else (_bitrev32(src) if mop == 2 else src)
                if arg1 == 0:
                    out_pins = (
                        _rotl32(val, self.out_base),
                        _rotl32(_lsb_mask(self.out_count), self.out_base),
                    )
                elif arg1 == 1:
                    self.x = val
                elif arg1 == 2:
                    self.y = val
                elif arg1 == 3:
                    out_dirs = (
                        _rotl32(val, self.out_base),
                        _rotl32(_lsb_mask(self.out_count), self.out_base),
                    )
                elif arg1 == 5:
                    pc_override = True
                    pc_target = val & 0x1F
                elif arg1 == 6:
                    self.isr = val
                    self.isr_cnt = 0
                elif arg1 == 7:
                    self.osr = val
                    self.osr_cnt = 0
                    explicit_osr = True
            elif op == 7:  # SET
                if arg1 == 0:
                    out_pins = (
                        _rotl32(arg2, self.set_base),
                        _rotl32(_lsb_mask(self.set_count), self.set_base),
                    )
                elif arg1 == 1:
                    self.x = arg2
                elif arg1 == 2:
                    self.y = arg2
                elif arg1 == 4:
                    out_dirs = (
                        _rotl32(arg2, self.set_base),
                        _rotl32(_lsb_mask(self.set_count), self.set_base),
                    )

            if stalled:
                self.stalled = True
            else:
                self.stalled = False
                self.delay = instr_delay
                if pc_override:
                    self.pc = pc_target
                elif self.pc == self.wrap_top:
                    self.pc = self.wrap_bottom
                else:
                    self.pc = (self.pc + 1) & 0x1F

        # Background autopull
        if (
            self.autopull
            and not explicit_osr
            and self.osr_cnt >= pull_th
            and self.tx_fifo
            and not tx_popped
        ):
            self.osr = self.tx_fifo.pop(0)
            self.osr_cnt = 0

        # Resolve pad writes (side-set beats OUT/SET)
        for val, mask in (out_pins, side_pins):
            self.pad_out = (self.pad_out & ~mask) | (val & mask)
        for val, mask in (out_dirs, side_dirs):
            self.pad_oe = (self.pad_oe & ~mask) | (val & mask)

        return self.pad_out, self.pad_oe
