"""Comprehensive cocotb verification suite for ahb5_pio_top (RP2350 PIO v1)."""

from __future__ import annotations

import sys
from pathlib import Path

from typing import Any

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, ReadOnly, RisingEdge

# Allow importing tb/model/pio_model.py
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "model"))

from bus_bfm import RESP_ERROR as HRESP_ERROR
from bus_bfm import RESP_OKAY as HRESP_OKAY
from bus_bfm import make_bfm
from pio_model import (
    ALIAS_CLR,
    ALIAS_SET,
    ALIAS_XOR,
    REG_CTRL,
    REG_DBG_CFGINFO,
    REG_DBG_PADOE,
    REG_DBG_PADOUT,
    REG_FDEBUG,
    REG_FLEVEL,
    REG_FSTAT,
    REG_INPUT_SYNC_BYPASS,
    REG_INTR,
    REG_IRQ,
    REG_IRQ0_INTE,
    REG_IRQ0_INTF,
    REG_IRQ0_INTS,
    REG_IRQ1_INTE,
    REG_IRQ_FORCE,
    REG_INSTR_MEM0,
    REG_RXF0,
    REG_RXF0_PUTGET0,
    REG_TXF0,
    SM_OFF_ADDR,
    SM_OFF_CLKDIV,
    SM_OFF_EXECCTRL,
    SM_OFF_INSTR,
    SM_OFF_PINCTRL,
    SM_OFF_SHIFTCTRL,
    PioSmModel,
    enc_in,
    enc_irq,
    enc_jmp,
    enc_mov,
    enc_mov_rxfifo_get,
    enc_mov_rxfifo_put,
    enc_nop,
    enc_out,
    enc_pull,
    enc_push,
    enc_set,
    enc_wait,
    reg_sm,
)


async def reset_dut(dut) -> Any:
    """Start 100 MHz clock, initialize bus & GPIOs, and apply active-low reset."""
    cocotb.start_soon(Clock(dut.clk_i, 10.0, unit="ns").start())
    bfm = make_bfm(dut)
    bfm.drive_idle()
    dut.gpio_in_i.value = 0
    dut.rst_ni.value = 0
    await ClockCycles(dut.clk_i, 4)
    dut.rst_ni.value = 1
    await RisingEdge(dut.clk_i)
    if bfm.bus_name == "ahb5":
        assert int(dut.hreadyout_o.value) == 1
        assert int(dut.hresp_o.value) == HRESP_OKAY
    elif bfm.bus_name == "axil":
        assert int(dut.bvalid_o.value) == 0
        assert int(dut.rvalid_o.value) == 0
        assert int(dut.awready_o.value) == 1
        assert int(dut.wready_o.value) == 1
        assert int(dut.arready_o.value) == 1
    return bfm


async def load_program(bfm: Any, instrs: list[int], origin: int = 0) -> None:
    """Write PIO instructions into INSTR_MEM[origin..]."""
    for i, word in enumerate(instrs):
        res = await bfm.write(REG_INSTR_MEM0 + 4 * (origin + i), word)
        assert res.resp == HRESP_OKAY


def pack_execctrl(
    *,
    side_en: int = 0,
    side_pindir: int = 0,
    jmp_pin: int = 0,
    out_en_sel: int = 0,
    inline_out_en: int = 0,
    out_sticky: int = 0,
    wrap_top: int = 31,
    wrap_bottom: int = 0,
    status_sel: int = 0,
    status_n: int = 0,
) -> int:
    return (
        ((side_en & 1) << 30)
        | ((side_pindir & 1) << 29)
        | ((jmp_pin & 0x1F) << 24)
        | ((out_en_sel & 0x1F) << 19)
        | ((inline_out_en & 1) << 18)
        | ((out_sticky & 1) << 17)
        | ((wrap_top & 0x1F) << 12)
        | ((wrap_bottom & 0x1F) << 7)
        | ((status_sel & 3) << 5)
        | (status_n & 0x1F)
    )


def pack_shiftctrl(
    *,
    fjoin_rx: int = 0,
    fjoin_tx: int = 0,
    pull_thresh: int = 0,
    push_thresh: int = 0,
    out_shiftdir: int = 1,
    in_shiftdir: int = 1,
    autopull: int = 0,
    autopush: int = 0,
    fjoin_rx_put: int = 0,
    fjoin_rx_get: int = 0,
    in_count: int = 0,
) -> int:
    return (
        ((fjoin_rx & 1) << 31)
        | ((fjoin_tx & 1) << 30)
        | ((pull_thresh & 0x1F) << 25)
        | ((push_thresh & 0x1F) << 20)
        | ((out_shiftdir & 1) << 19)
        | ((in_shiftdir & 1) << 18)
        | ((autopull & 1) << 17)
        | ((autopush & 1) << 16)
        | ((fjoin_rx_put & 1) << 15)
        | ((fjoin_rx_get & 1) << 14)
        | (in_count & 0x1F)
    )


def pack_pinctrl(
    *,
    sideset_count: int = 0,
    set_count: int = 5,
    out_count: int = 0,
    in_base: int = 0,
    sideset_base: int = 0,
    set_base: int = 0,
    out_base: int = 0,
) -> int:
    return (
        ((sideset_count & 7) << 29)
        | ((set_count & 7) << 26)
        | ((out_count & 0x3F) << 20)
        | ((in_base & 0x1F) << 15)
        | ((sideset_base & 0x1F) << 10)
        | ((set_base & 0x1F) << 5)
        | (out_base & 0x1F)
    )


# -----------------------------------------------------------------------------
# 1. Reset state, DBG_CFGINFO, atomic aliases (SET/CLR/XOR), AHB5 errors
# -----------------------------------------------------------------------------
@cocotb.test()
async def test_cfginfo_and_atomic_aliases(dut) -> None:
    """Verify RP2350 DBG_CFGINFO, atomic SET/CLR/XOR aliases, and AHB5 errors."""
    bfm = await reset_dut(dut)

    # DBG_CFGINFO: VERSION=1, IMEM_SIZE=32, SM_COUNT=4, FIFO_DEPTH=4
    res = await bfm.read(REG_DBG_CFGINFO)
    assert res.resp == HRESP_OKAY
    expected_cfg = (1 << 28) | (32 << 16) | (4 << 8) | 4
    assert res.rdata == expected_cfg, f"got 0x{res.rdata:08x}, expected 0x{expected_cfg:08x}"

    # FSTAT after reset: all TX and RX FIFOs empty, none full
    fstat = await bfm.read(REG_FSTAT)
    assert fstat.rdata == 0x0F00_0F00

    # Atomic SET / CLR / XOR on INPUT_SYNC_BYPASS
    await bfm.write(REG_INPUT_SYNC_BYPASS, 0x0000_00F0)
    await bfm.write(REG_INPUT_SYNC_BYPASS | ALIAS_SET, 0x0000_0F0F)
    assert (await bfm.read(REG_INPUT_SYNC_BYPASS)).rdata == 0x0000_0FFF

    await bfm.write(REG_INPUT_SYNC_BYPASS | ALIAS_CLR, 0x0000_00FF)
    assert (await bfm.read(REG_INPUT_SYNC_BYPASS)).rdata == 0x0000_0F00

    xor_res = await bfm.write(REG_INPUT_SYNC_BYPASS | ALIAS_XOR, 0x0000_FFFF)
    assert xor_res.resp == HRESP_OKAY
    assert xor_res.wait_cycles >= 1  # XOR performs 2-cycle RMW
    assert (await bfm.read(REG_INPUT_SYNC_BYPASS)).rdata == 0x0000_F0FF

    # Unaligned word access -> 2-cycle AHB5 ERROR response (AHB5 HSIZE check)
    if bfm.bus_name == "ahb5":
        err_res = await bfm.read(REG_INPUT_SYNC_BYPASS + 1, size=2)
        assert err_res.resp == HRESP_ERROR

    # Unmapped CSR address -> 2-cycle AHB5 ERROR response
    bad_addr = await bfm.read(0x3FC)
    assert bad_addr.resp == HRESP_ERROR


# -----------------------------------------------------------------------------
# 2. SET, JMP (X--), wrap, delay, side-set (mandatory + optional)
# -----------------------------------------------------------------------------
@cocotb.test()
async def test_set_jmp_wrap_delay_sideset(dut) -> None:
    """Verify SET, JMP X--, wrap, delay cycles, and optional side-set."""
    bfm = await reset_dut(dut)

    # Program (optional 1-bit side-set on GPIO 1, SET on GPIO 0):
    #   0: set x, 2                  ; X = 2 (loop 3 times: 2, 1, 0)
    #   1: set pins, 1    side 0 [1] ; GPIO0=1, GPIO1=0, hold 2 cycles
    #   2: jmp x--, 1     side 1     ; GPIO1=1, loop while X!=0 before dec
    #   3: set pins, 0               ; GPIO0=0 (no side-set -> GPIO1 stays 1)
    #   4: jmp 4                     ; halt here
    prog = [
        enc_set(1, 2),
        enc_set(0, 1, delay=1, side=0, side_bits=1, side_opt=True),
        enc_jmp(2, 1, side=1, side_bits=1, side_opt=True),
        enc_set(0, 0),
        enc_jmp(0, 4),
    ]
    await load_program(bfm, prog)

    # First set both GPIO0 and GPIO1 as outputs via a forced SET PINDIRS, 3
    await bfm.write(reg_sm(0, SM_OFF_PINCTRL), pack_pinctrl(set_count=2, set_base=0))
    await bfm.write(reg_sm(0, SM_OFF_INSTR), enc_set(4, 3))
    await ClockCycles(dut.clk_i, 2)

    # Now map SET to GPIO0 only (set_count=1) and optional side-set to GPIO1
    await bfm.write(reg_sm(0, SM_OFF_PINCTRL), pack_pinctrl(
        sideset_count=2, set_count=1, sideset_base=1, set_base=0,
    ))
    await bfm.write(reg_sm(0, SM_OFF_EXECCTRL), pack_execctrl(side_en=1, wrap_top=4, wrap_bottom=0))
    await bfm.write(reg_sm(0, SM_OFF_CLKDIV), 1 << 16)
    await bfm.write(REG_CTRL, 0x101)  # CLKDIV_RESTART0 | SM_ENABLE0

    # Sample GPIO outputs over 16 cycles
    samples = []
    for _ in range(16):
        await RisingEdge(dut.clk_i)
        await ReadOnly()
        samples.append((int(dut.gpio_out_o.value) & 3, int(dut.gpio_oe_o.value) & 3))

    # Exit ReadOnly phase before driving AHB5 signals
    await RisingEdge(dut.clk_i)

    # After loop completes (PC == 4): GPIO0=0, GPIO1=1, OE=3
    assert (await bfm.read(reg_sm(0, SM_OFF_ADDR))).rdata == 4
    assert (int(dut.gpio_out_o.value) & 3) == 0b10
    assert (int(dut.gpio_oe_o.value) & 3) == 0b11
    # Verify GPIO1 toggled 0 -> 1 three times during the X-- loop
    g1_edges = sum(
        1 for i in range(1, len(samples)) if (samples[i - 1][0] & 2) == 0 and (samples[i][0] & 2) == 2
    )
    assert g1_edges == 3, f"expected 3 rising edges on GPIO1, got {g1_edges}: {samples}"


# -----------------------------------------------------------------------------
# 3. Fractional clock divider (2.5) + lockstep restart across SM0 & SM1
# -----------------------------------------------------------------------------
@cocotb.test()
async def test_fractional_clkdiv_and_lockstep(dut) -> None:
    """Verify 2.5 fractional divider cadence and multi-SM lockstep."""
    bfm = await reset_dut(dut)

    # Toggle GPIO0 (SM0) and GPIO1 (SM1) every SM clock enable:
    #   0: set pins, 1
    #   1: set pins, 0  (wraps to 0)
    await load_program(bfm, [enc_set(0, 1), enc_set(0, 0)])

    for sm in (0, 1):
        await bfm.write(reg_sm(sm, SM_OFF_PINCTRL), pack_pinctrl(set_count=1, set_base=sm))
        await bfm.write(reg_sm(sm, SM_OFF_EXECCTRL), pack_execctrl(wrap_top=1, wrap_bottom=0))
        # Divisor = 2.5 (INT=2, FRAC=128)
        await bfm.write(reg_sm(sm, SM_OFF_CLKDIV), (2 << 16) | (128 << 8))

    # Restart both clock dividers and enable both SMs simultaneously
    await bfm.write(REG_CTRL, 0x0303)

    edges_sm0 = []
    prev = 0
    for cyc in range(30):
        await RisingEdge(dut.clk_i)
        g = int(dut.gpio_out_o.value) & 3
        # SM0 and SM1 must stay in exact lockstep every single cycle!
        assert ((g >> 0) & 1) == ((g >> 1) & 1), f"lockstep broken at cyc {cyc}: g={g:02b}"
        if (g & 1) != prev:
            edges_sm0.append(cyc)
            prev = g & 1

    # Intervals between toggles at div=2.5 must alternate 2, 3, 2, 3, ...
    diffs = [edges_sm0[i + 1] - edges_sm0[i] for i in range(len(edges_sm0) - 1)]
    assert len(diffs) >= 8
    assert all(d in (2, 3) for d in diffs), f"unexpected intervals: {diffs}"
    assert sum(diffs[:8]) == 20, f"8 intervals at 2.5 must total 20 cycles, got {diffs[:8]}"


# -----------------------------------------------------------------------------
# 4. FIFOs, OUT/IN, AUTOPULL/AUTOPUSH, FJOIN_TX/RX, FDEBUG
# -----------------------------------------------------------------------------
@cocotb.test()
async def test_fifo_autopull_autopush_and_join(dut) -> None:
    """Verify TX->OSR->OUT->ISR->RX loopback with autopull/autopush and FJOIN."""
    bfm = await reset_dut(dut)

    # Program: shift 8 bits out to X, shift 8 bits in from X (4x per 32-bit word)
    #   0: out x, 8
    #   1: in  x, 8   (wrap 1 -> 0)
    await load_program(bfm, [enc_out(1, 8), enc_in(1, 8)])

    await bfm.write(reg_sm(0, SM_OFF_EXECCTRL), pack_execctrl(wrap_top=1, wrap_bottom=0))
    await bfm.write(
        reg_sm(0, SM_OFF_SHIFTCTRL),
        pack_shiftctrl(
            out_shiftdir=1,
            in_shiftdir=1,
            autopull=1,
            autopush=1,
            pull_thresh=32 % 32,
            push_thresh=32 % 32,
        ),
    )
    await bfm.write(reg_sm(0, SM_OFF_CLKDIV), 1 << 16)

    words = [0x1122_3344, 0xCAFE_BABE, 0xDEAD_BEEF, 0x0123_4567]
    for w in words:
        await bfm.write(REG_TXF0, w)

    # Verify TX level == 4 and TXFULL == 1
    assert ((await bfm.read(REG_FLEVEL)).rdata & 0xF) == 4
    assert ((await bfm.read(REG_FSTAT)).rdata >> 16) & 1 == 1

    # Overflow TX FIFO -> FDEBUG.TXOVER[0] must set
    await bfm.write(REG_TXF0, 0xBAD0_0000)
    assert ((await bfm.read(REG_FDEBUG)).rdata >> 16) & 1 == 1
    await bfm.write(REG_FDEBUG, 1 << 16)  # W1C
    assert ((await bfm.read(REG_FDEBUG)).rdata >> 16) & 1 == 0

    # Enable SM0 and let all 4 words loop through
    await bfm.write(REG_CTRL, 0x101)
    await ClockCycles(dut.clk_i, 50)

    # All 4 words should appear in RX FIFO in order (shift right out + shift right in = identity)
    assert (((await bfm.read(REG_FLEVEL)).rdata >> 4) & 0xF) == 4
    for expected in words:
        got = (await bfm.read(REG_RXF0)).rdata
        assert got == expected, f"got 0x{got:08x}, expected 0x{expected:08x}"

    # Verify FJOIN_TX gives 8-deep TX FIFO and flushes on mode change
    await bfm.write(REG_CTRL, 0x0)  # disable SM0
    await bfm.write(reg_sm(0, SM_OFF_SHIFTCTRL), pack_shiftctrl(fjoin_tx=1))
    for i in range(8):
        await bfm.write(REG_TXF0, 0xA0 + i)
    assert ((await bfm.read(REG_FLEVEL)).rdata & 0xF) == 8
    assert ((await bfm.read(REG_FSTAT)).rdata >> 16) & 1 == 1
    # RX FIFO is disabled when FJOIN_TX=1 -> both RXFULL and RXEMPTY are 1
    fstat = (await bfm.read(REG_FSTAT)).rdata
    assert (fstat & 1) == 1 and ((fstat >> 8) & 1) == 1

    # Both FJOIN_TX=1 and FJOIN_RX=1 -> both TX and RX FIFOs are disabled
    await bfm.write(reg_sm(0, SM_OFF_SHIFTCTRL), pack_shiftctrl(fjoin_tx=1, fjoin_rx=1))
    await RisingEdge(dut.clk_i)
    fstat_both = (await bfm.read(REG_FSTAT)).rdata
    assert (fstat_both & 1) == 1 and ((fstat_both >> 8) & 1) == 1   # RXFULL & RXEMPTY
    assert ((fstat_both >> 16) & 1) == 1 and ((fstat_both >> 24) & 1) == 1  # TXFULL & TXEMPTY
    assert ((await bfm.read(REG_FLEVEL)).rdata & 0xFF) == 0


# -----------------------------------------------------------------------------
# 5. RP2350 v1 extensions: RXFIFO PUT/GET, WAIT JMPPIN, MOV PINDIRS, IN_COUNT, STATUS_IRQ
# -----------------------------------------------------------------------------
@cocotb.test()
async def test_rp2350_v1_extensions(dut) -> None:
    """Verify all RP2350 PIO v1 ISA and register extensions."""
    bfm = await reset_dut(dut)
    # Bypass input synchronizers so GPIO inputs are visible immediately in test
    await bfm.write(REG_INPUT_SYNC_BYPASS, 0xFFFF_FFFF)

    # --- 5a. FJOIN_RX_PUT + MOV rxfifo[imm/y], ISR + CPU RXF0_PUTGET read ---
    await bfm.write(
        reg_sm(0, SM_OFF_SHIFTCTRL),
        pack_shiftctrl(fjoin_rx_put=1, in_count=5),
    )
    # Drive GPIO[7:0] = 0xFF; with IN_COUNT=5, MOV ISR, PINS must mask to 0x1F!
    dut.gpio_in_i.value = 0x0000_00FF
    await bfm.write(reg_sm(0, SM_OFF_PINCTRL), pack_pinctrl(in_base=0, out_base=8, out_count=4))
    # Force: MOV ISR, PINS (dst=6, src=0)
    await bfm.write(reg_sm(0, SM_OFF_INSTR), enc_mov(6, 0))
    await ClockCycles(dut.clk_i, 2)
    # Force: MOV rxfifo[2], ISR
    await bfm.write(reg_sm(0, SM_OFF_INSTR), enc_mov_rxfifo_put(2))
    await ClockCycles(dut.clk_i, 2)
    assert (await bfm.read(REG_RXF0_PUTGET0 + 4 * 2)).rdata == 0x0000_001F

    # --- 5b. FJOIN_RX_GET + CPU write RXF0_PUTGET + MOV OSR, rxfifo[y] ---
    await bfm.write(reg_sm(0, SM_OFF_SHIFTCTRL), pack_shiftctrl(fjoin_rx_get=1))
    await bfm.write(REG_RXF0_PUTGET0 + 4 * 3, 0x0000_000A)
    await bfm.write(reg_sm(0, SM_OFF_INSTR), enc_set(2, 3))          # SET Y, 3
    await ClockCycles(dut.clk_i, 2)
    await bfm.write(reg_sm(0, SM_OFF_INSTR), enc_mov_rxfifo_get(None))  # MOV OSR, rxfifo[y]
    await ClockCycles(dut.clk_i, 2)
    # RP2350 MOV PINDIRS, OSR (dst=3, src=7) -> GPIO[11:8] OE = 0xA
    await bfm.write(reg_sm(0, SM_OFF_INSTR), enc_mov(3, 7))
    await ClockCycles(dut.clk_i, 2)
    assert ((int(dut.gpio_oe_o.value) >> 8) & 0xF) == 0xA
    assert (((await bfm.read(REG_DBG_PADOE)).rdata >> 8) & 0xF) == 0xA

    # --- 5c. RP2350 WAIT 1 JMPPIN + 2 and EXECCTRL.STATUS_SEL = IRQ ---
    # JMP_PIN = 16 -> JMPPIN + 2 = GPIO 18
    await bfm.write(
        reg_sm(0, SM_OFF_EXECCTRL),
        pack_execctrl(jmp_pin=16, status_sel=2, status_n=3, wrap_top=3, wrap_bottom=3),
    )
    prog = [
        enc_wait(1, 3, 2),          # 0: wait 1 jmppin + 2  (GPIO 18)
        enc_mov(1, 5),              # 1: mov x, status      (IRQ flag 3)
        enc_mov(0, 1),              # 2: mov pins, x        (output X[3:0] on GPIO[11:8])
        enc_jmp(0, 3),              # 3: halt
    ]
    await load_program(bfm, prog)
    await bfm.write(reg_sm(0, SM_OFF_INSTR), enc_jmp(0, 0))  # PC = 0
    await ClockCycles(dut.clk_i, 2)
    await bfm.write(REG_IRQ_FORCE, 1 << 3)  # raise IRQ flag 3
    await bfm.write(REG_CTRL, 0x101)        # enable SM0
    await ClockCycles(dut.clk_i, 5)
    # Still stalled at PC=0 waiting for GPIO 18 == 1
    assert (await bfm.read(reg_sm(0, SM_OFF_ADDR))).rdata == 0

    dut.gpio_in_i.value = 1 << 18
    await ClockCycles(dut.clk_i, 8)
    assert (await bfm.read(reg_sm(0, SM_OFF_ADDR))).rdata == 3
    # STATUS_SEL=IRQ and IRQ flag 3 was set -> X = 0xFFFF_FFFF -> GPIO[11:8] = 0xF
    assert ((int(dut.gpio_out_o.value) >> 8) & 0xF) == 0xF


# -----------------------------------------------------------------------------
# 6. Multi-SM IRQ REL synchronization + system interrupts + pin priority
# -----------------------------------------------------------------------------
@cocotb.test()
async def test_irq_rel_interrupts_and_pin_priority(dut) -> None:
    """Verify IRQ REL across SMs, WAIT 1 IRQ clear, IRQ0/IRQ1, and SM priority."""
    bfm = await reset_dut(dut)

    # SM1 sets IRQ 0 REL -> flag (0 + 1) % 4 = 1, then halts
    # SM2 waits on IRQ 1 (THIS), then sets GPIO0 = 1
    # SM0 tries to drive GPIO0 = 0 every cycle -> SM2 must win priority over SM0!
    prog = [
        enc_set(0, 0),                    # 0 (SM0): set pins, 0 (wrap 0->0)
        enc_irq(0, 0, irq_mode=2),        # 1 (SM1): irq set 0 rel  -> sets flag 1
        enc_jmp(0, 2),                    # 2 (SM1): halt
        enc_wait(1, 2, 1, irq_mode=0),    # 3 (SM2): wait 1 irq 1 (clears flag 1!)
        enc_set(0, 1),                    # 4 (SM2): set pins, 1 (wrap 4->4)
    ]
    await load_program(bfm, prog)

    await bfm.write(reg_sm(0, SM_OFF_PINCTRL), pack_pinctrl(set_count=1, set_base=0))
    await bfm.write(reg_sm(0, SM_OFF_EXECCTRL), pack_execctrl(wrap_top=0, wrap_bottom=0))

    await bfm.write(reg_sm(1, SM_OFF_EXECCTRL), pack_execctrl(wrap_top=2, wrap_bottom=2))
    await bfm.write(reg_sm(1, SM_OFF_INSTR), enc_jmp(0, 1))

    await bfm.write(reg_sm(2, SM_OFF_PINCTRL), pack_pinctrl(set_count=1, set_base=0))
    await bfm.write(reg_sm(2, SM_OFF_EXECCTRL), pack_execctrl(wrap_top=4, wrap_bottom=4))
    await bfm.write(reg_sm(2, SM_OFF_INSTR), enc_jmp(0, 3))

    # Enable IRQ0 for SM IRQ flag 1 (bit 8 + 1 = 9)
    await bfm.write(REG_IRQ0_INTE, 1 << 9)
    await bfm.write(REG_IRQ1_INTE, 0)

    # Start SM0 and SM2 first (SM2 blocks on IRQ 1)
    await bfm.write(REG_CTRL, 0x0505)
    await ClockCycles(dut.clk_i, 5)
    assert (await bfm.read(reg_sm(2, SM_OFF_ADDR))).rdata == 3
    assert int(dut.irq_o.value) == 0

    # Now start SM1 -> raises IRQ 1 -> SM2 wakes, clears IRQ 1, and beats SM0 on GPIO0!
    await bfm.write(REG_CTRL | ALIAS_SET, 0x0002)
    await ClockCycles(dut.clk_i, 8)
    assert (await bfm.read(reg_sm(2, SM_OFF_ADDR))).rdata == 4
    assert (await bfm.read(REG_IRQ)).rdata == 0  # WAIT 1 IRQ cleared flag 1
    assert (int(dut.gpio_out_o.value) & 1) == 1  # SM2 > SM0 priority!
    assert ((await bfm.read(REG_DBG_PADOUT)).rdata & 1) == 1

    # Verify IRQ0_INTF forces irq_o[0] without touching internal PIO IRQ flags
    await bfm.write(REG_IRQ0_INTF, 1 << 9)
    await RisingEdge(dut.clk_i)
    assert (int(dut.irq_o.value) & 1) == 1
    assert ((await bfm.read(REG_IRQ0_INTS)).rdata >> 9) & 1 == 1
    assert ((await bfm.read(REG_INTR)).rdata >> 9) & 1 == 0


# -----------------------------------------------------------------------------
# 7. Cycle-exact lockstep differential test against Python PioSmModel
# -----------------------------------------------------------------------------
@cocotb.test()
async def test_cycle_exact_uart_tx_lockstep(dut) -> None:
    """Compare RTL vs Python PioSmModel every single cycle on a UART-TX program."""
    bfm = await reset_dut(dut)

    # Classic RP2040/RP2350 UART TX PIO program (1-bit optional side-set on GPIO0,
    # OUT on GPIO0, 4 cycles per bit):
    #   0: pull       side 1 [3]  ; idle high, wait for byte
    #   1: set x, 7   side 0 [3]  ; start bit (low) for 4 cycles, 8 data bits
    #   2: out pins, 1       [2]  ; shift 1 bit out (3 cycles)
    #   3: jmp x--, 2             ; loop (1 cycle -> 4 cycles/bit total!)
    #   (wrap 3 -> 0)
    prog = [
        enc_pull(if_empty=False, block=True, delay=3, side=1, side_bits=1, side_opt=True),
        enc_set(1, 7, delay=3, side=0, side_bits=1, side_opt=True),
        enc_out(0, 1, delay=2),
        enc_jmp(2, 2),
    ]
    await load_program(bfm, prog)

    # Configure RTL SM0
    await bfm.write(reg_sm(0, SM_OFF_PINCTRL), pack_pinctrl(
        sideset_count=2, out_count=1, sideset_base=0, out_base=0,
    ))
    await bfm.write(reg_sm(0, SM_OFF_EXECCTRL), pack_execctrl(
        side_en=1, wrap_top=3, wrap_bottom=0,
    ))
    await bfm.write(reg_sm(0, SM_OFF_SHIFTCTRL), pack_shiftctrl(out_shiftdir=1))
    await bfm.write(reg_sm(0, SM_OFF_CLKDIV), 1 << 16)

    # Pre-load two bytes into TX FIFO
    await bfm.write(REG_TXF0, 0x55)
    await bfm.write(REG_TXF0, 0xA3)

    # Mirror exact same configuration in Python reference model
    imem = prog + [0] * (32 - len(prog))
    model = PioSmModel(
        sm_id=0,
        div_int=1,
        div_frac=0,
        side_en=True,
        wrap_top=3,
        wrap_bottom=0,
        out_shiftdir=1,
        sideset_count=2,
        out_count=1,
        sideset_base=0,
        out_base=0,
        tx_fifo=[0x55, 0xA3],
    )

    # Enable SM0 and restart clkdiv. Launch the write concurrently so we sync
    # on the exact cycle CTRL commits (bus-latency independent across AHB5/AXIL).
    wr_task = cocotb.start_soon(bfm.write(REG_CTRL, 0x101))
    for _ in range(10):
        await RisingEdge(dut.clk_i)
        await ReadOnly()
        if int(dut.u_subsys.u_core.sm_enable.value) & 1:
            break
    else:
        raise AssertionError("CTRL.SM_ENABLE0 never asserted")
    # CLKDIV_RESTART0 is active on this cycle; advance past it before lockstep compare.
    await RisingEdge(dut.clk_i)

    for cyc in range(95):
        await RisingEdge(dut.clk_i)
        await ReadOnly()
        exp_out, exp_oe = model.step(imem, enabled=True)
        got_out = int(dut.gpio_out_o.value)
        got_oe = int(dut.gpio_oe_o.value)
        assert got_out == exp_out, (
            f"cycle {cyc}: gpio_out mismatch RTL=0x{got_out:08x} MODEL=0x{exp_out:08x} "
            f"(model pc={model.pc}, delay={model.delay}, x={model.x})"
        )
        assert got_oe == exp_oe, f"cycle {cyc}: gpio_oe mismatch"
    await wr_task


# -----------------------------------------------------------------------------
# 8. MOV invert/bit-reverse, OUT EXEC, OUT_STICKY + INLINE_OUT_EN, SM_RESTART
# -----------------------------------------------------------------------------
@cocotb.test()
async def test_mov_ops_exec_sticky_and_restart(dut) -> None:
    """Verify MOV invert/bitrev, OUT EXEC, OUT_STICKY + INLINE_OUT_EN, and SM_RESTART."""
    bfm = await reset_dut(dut)

    # 8a. MOV invert (~) and bit-reverse (::) via forced instructions + RX FIFO push
    await bfm.write(REG_TXF0, 0x0000_00F0)
    await bfm.write(reg_sm(0, SM_OFF_INSTR), enc_pull(block=True))  # OSR = 0x0000_00F0
    await ClockCycles(dut.clk_i, 2)
    await bfm.write(reg_sm(0, SM_OFF_INSTR), enc_mov(6, 7, op=1))   # MOV ISR, ~OSR
    await ClockCycles(dut.clk_i, 2)
    await bfm.write(reg_sm(0, SM_OFF_INSTR), enc_push(block=True))
    await ClockCycles(dut.clk_i, 2)
    assert (await bfm.read(REG_RXF0)).rdata == 0xFFFF_FF0F

    await bfm.write(reg_sm(0, SM_OFF_INSTR), enc_mov(6, 7, op=2))   # MOV ISR, ::OSR
    await ClockCycles(dut.clk_i, 2)
    await bfm.write(reg_sm(0, SM_OFF_INSTR), enc_push(block=True))
    await ClockCycles(dut.clk_i, 2)
    assert (await bfm.read(REG_RXF0)).rdata == 0x0F00_0000

    # 8b. OUT EXEC: pull an encoded `SET PINS, 5` from TX FIFO and execute it
    await bfm.write(reg_sm(0, SM_OFF_PINCTRL), pack_pinctrl(set_count=3, set_base=0))
    await bfm.write(reg_sm(0, SM_OFF_EXECCTRL), pack_execctrl(wrap_top=2, wrap_bottom=2))
    prog = [
        enc_pull(block=True),   # 0: pull
        enc_out(7, 16),         # 1: out exec, 16  -> runs SET PINS, 5 next cycle
        enc_jmp(0, 2),          # 2: halt
    ]
    await load_program(bfm, prog)
    await bfm.write(REG_TXF0, enc_set(0, 5))
    await bfm.write(reg_sm(0, SM_OFF_INSTR), enc_jmp(0, 0))
    await ClockCycles(dut.clk_i, 2)
    await bfm.write(REG_CTRL, 0x101)
    await ClockCycles(dut.clk_i, 10)
    assert (int(dut.gpio_out_o.value) & 7) == 5

    # 8c. Forced stalled instruction sets EXECCTRL.EXEC_STALLED, SM_RESTART clears it
    await bfm.write(REG_CTRL, 0)  # disable SM0
    await bfm.write(reg_sm(0, SM_OFF_INSTR), enc_pull(block=True))  # TX FIFO is empty -> stalls!
    await ClockCycles(dut.clk_i, 3)
    assert ((await bfm.read(reg_sm(0, SM_OFF_EXECCTRL))).rdata >> 31) & 1 == 1
    await bfm.write(REG_CTRL, 1 << 4)  # SM_RESTART0
    await ClockCycles(dut.clk_i, 2)
    assert ((await bfm.read(reg_sm(0, SM_OFF_EXECCTRL))).rdata >> 31) & 1 == 0


# -----------------------------------------------------------------------------
# 9. Regression tests for all review-identified bugs
# -----------------------------------------------------------------------------
@cocotb.test()
async def test_regression_review_bugs(dut) -> None:
    """Directed regressions for pio_clkdiv, pio_fifo, pio_sm, and pio_core fixes."""
    bfm = await reset_dut(dut)

    # 9a. pio_clkdiv RTL-001: div_int=0 with illegal div_frac=0x80 must NOT wrap to 1-cycle period
    await load_program(bfm, [enc_set(0, 1), enc_set(0, 0)])
    await bfm.write(reg_sm(0, SM_OFF_PINCTRL), pack_pinctrl(set_count=1, set_base=0))
    await bfm.write(reg_sm(0, SM_OFF_EXECCTRL), pack_execctrl(wrap_top=1, wrap_bottom=0))
    await bfm.write(reg_sm(0, SM_OFF_CLKDIV), (0 << 16) | (0x80 << 8))
    await bfm.write(REG_CTRL, 0x101)  # CLKDIV_RESTART0 | SM_ENABLE0
    await ClockCycles(dut.clk_i, 20)
    # Only the very first instruction (PC 0 -> 1) should have executed; next tick is 65536 cycles away!
    assert (await bfm.read(reg_sm(0, SM_OFF_ADDR))).rdata == 1
    await bfm.write(REG_CTRL, 0)

    # 9b. pio_sm RTL-001: chained OUT EXEC -> MOV EXEC -> SET PINS, 6
    await bfm.write(reg_sm(0, SM_OFF_PINCTRL), pack_pinctrl(set_count=3, set_base=0))
    await bfm.write(reg_sm(0, SM_OFF_EXECCTRL), pack_execctrl(wrap_top=2, wrap_bottom=2))
    await bfm.write(reg_sm(0, SM_OFF_CLKDIV), 1 << 16)
    await bfm.write(reg_sm(0, SM_OFF_SHIFTCTRL), pack_shiftctrl(out_shiftdir=1))
    # Load X = encoded `SET PINS, 6` via TX FIFO -> OUT X, 16, then OUT EXEC, 16 runs `MOV EXEC, X`
    prog_chain = [
        enc_pull(block=True),   # 0: pull {MOV EXEC, X (hi16), SET PINS, 6 (lo16)}
        enc_out(1, 16),         # 1: out x, 16     -> X = SET PINS, 6
        enc_out(7, 16),         # 2: out exec, 16  -> runs MOV EXEC, X -> runs SET PINS, 6
        enc_jmp(0, 3),          # 3: halt
    ]
    await load_program(bfm, prog_chain)
    await bfm.write(reg_sm(0, SM_OFF_EXECCTRL), pack_execctrl(wrap_top=3, wrap_bottom=3))
    word_chain = (enc_mov(4, 1) << 16) | enc_set(0, 6)
    await bfm.write(REG_TXF0, word_chain)
    await bfm.write(reg_sm(0, SM_OFF_INSTR), enc_jmp(0, 0))
    await ClockCycles(dut.clk_i, 2)
    await bfm.write(REG_CTRL, 0x101)
    await ClockCycles(dut.clk_i, 12)
    assert (int(dut.gpio_out_o.value) & 7) == 6, "Chained OUT EXEC -> MOV EXEC was dropped"
    await bfm.write(REG_CTRL, 0)

    # 9c. pio_sm RTL-002: SM_RESTART must suppress tx_pop_o on the restart cycle
    await load_program(bfm, [enc_pull(block=True), enc_jmp(0, 1)])
    await bfm.write(reg_sm(0, SM_OFF_EXECCTRL), pack_execctrl(wrap_top=1, wrap_bottom=1))
    await bfm.write(reg_sm(0, SM_OFF_INSTR), enc_jmp(0, 0))
    await ClockCycles(dut.clk_i, 2)
    await bfm.write(REG_TXF0, 0x1234_5678)
    assert ((await bfm.read(REG_FLEVEL)).rdata & 0xF) == 1
    # Enable SM0 and assert SM_RESTART0 together: catch the exact restart cycle
    # (independent of bus BVALID latency) and assert tx_pop_o remains 0.
    wr_restart = cocotb.start_soon(bfm.write(REG_CTRL, (1 << 4) | 1))
    saw_restart = False
    for _ in range(10):
        await RisingEdge(dut.clk_i)
        await ReadOnly()
        if int(dut.u_subsys.u_core.sm_restart.value) & 1:
            assert int(dut.u_subsys.u_core.sm_tx_pop.value) & 1 == 0, "SM_RESTART leaked a TX FIFO pop"
            saw_restart = True
            break
    assert saw_restart, "CTRL.SM_RESTART0 pulse was never observed"
    await wr_restart
    await RisingEdge(dut.clk_i)
    await bfm.write(REG_CTRL, 0)
    # Drain TX FIFO if still non-empty
    await bfm.write(reg_sm(0, SM_OFF_INSTR), enc_pull(block=False))
    await ClockCycles(dut.clk_i, 2)

    # 9d. ahb5_pio_core RTL-002: SMx_INSTR readback returns stalled forced instruction, not IMEM[PC]
    forced_pull = enc_pull(block=True, side=None)
    await load_program(bfm, [enc_nop()])
    await bfm.write(reg_sm(0, SM_OFF_INSTR), enc_jmp(0, 0))
    await ClockCycles(dut.clk_i, 2)
    await bfm.write(reg_sm(0, SM_OFF_INSTR), forced_pull)  # TX FIFO is empty -> stalls!
    await ClockCycles(dut.clk_i, 2)
    assert (await bfm.read(reg_sm(0, SM_OFF_INSTR))).rdata == forced_pull
    await bfm.write(REG_CTRL, 1 << 4)  # SM_RESTART0 clears stalled forced instruction
    await ClockCycles(dut.clk_i, 2)
    assert (await bfm.read(reg_sm(0, SM_OFF_INSTR))).rdata == enc_nop()

    # 9e. ahb5_pio_core RTL-001: FDEBUG per-bit W1C preserves other SM bits
    # Trigger TXOVER on both SM0 and SM1 by pushing 5 words into each 4-deep TX FIFO
    for sm in (0, 1):
        for i in range(5):
            await bfm.write(REG_TXF0 + 4 * sm, i)
    fdbg = (await bfm.read(REG_FDEBUG)).rdata
    assert ((fdbg >> 16) & 0x3) == 0x3
    # Clear only SM0 TXOVER (bit 16); SM1 TXOVER (bit 17) must remain 1
    await bfm.write(REG_FDEBUG, 1 << 16)
    fdbg2 = (await bfm.read(REG_FDEBUG)).rdata
    assert ((fdbg2 >> 16) & 0x3) == 0x2

    # 9f. pio_fifo RTL-001: switching FJOIN_TX (level=8) -> Normal flushes cleanly with no overflow
    await bfm.write(REG_FDEBUG, 0xFFFF_FFFF)
    await bfm.write(reg_sm(0, SM_OFF_SHIFTCTRL), pack_shiftctrl(fjoin_tx=1))
    for i in range(8):
        await bfm.write(REG_TXF0, i)
    assert ((await bfm.read(REG_FLEVEL)).rdata & 0xF) == 8
    await bfm.write(reg_sm(0, SM_OFF_SHIFTCTRL), pack_shiftctrl(fjoin_tx=0))
    # Immediately check level <= 4 (flushed to 0) and no spurious TXOVER/RXUNDER
    assert ((await bfm.read(REG_FLEVEL)).rdata & 0xF) == 0
    assert (await bfm.read(REG_FDEBUG)).rdata == 0
