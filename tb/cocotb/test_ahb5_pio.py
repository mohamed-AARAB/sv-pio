"""cocotb verification suite for ahb5_pio_top (AMBA 5 AHB subordinate)."""

from __future__ import annotations

import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, RisingEdge

from ahb5_bfm import HRESP_ERROR, HRESP_OKAY, Ahb5ManagerBFM

REG_STRIDE = 4
REG_ID = 0 * REG_STRIDE
REG_VERSION = 1 * REG_STRIDE
REG_CTRL = 2 * REG_STRIDE
REG_STATUS = 3 * REG_STRIDE
REG_SCRATCH = 4 * REG_STRIDE
REG_IRQ_EN = 5 * REG_STRIDE
REG_IRQ_STAT = 6 * REG_STRIDE

DATA_MASK = (1 << 32) - 1


async def reset_dut(dut) -> Ahb5ManagerBFM:
    """Start clock, initialize bus, and apply active-low reset."""
    cocotb.start_soon(Clock(dut.clk_i, 5.0, units="ns").start())
    bfm = Ahb5ManagerBFM(dut)
    bfm.drive_idle()
    dut.rst_ni.value = 0
    await ClockCycles(dut.clk_i, 4)
    dut.rst_ni.value = 1
    await RisingEdge(dut.clk_i)
    assert int(dut.hreadyout_o.value) == 1, "HREADYOUT must be 1 after reset"
    assert int(dut.hresp_o.value) == HRESP_OKAY, "HRESP must be OKAY after reset"
    return bfm


@cocotb.test()
async def test_id_and_version_read(dut) -> None:
    """Verify fixed read-only ID and VERSION CSRs."""
    bfm = await reset_dut(dut)

    res_id = await bfm.read(REG_ID)
    assert res_id.resp == HRESP_OKAY
    assert (res_id.rdata & 0xFFFF_FFFF) == 0x5649_5001

    res_ver = await bfm.read(REG_VERSION)
    assert res_ver.resp == HRESP_OKAY
    assert (res_ver.rdata & 0xFFFF_FFFF) == 0x0001_0000


@cocotb.test()
async def test_scratch_word_and_byte_strobes(dut) -> None:
    """Verify full-word and sub-word byte-strobed writes to SCRATCH."""
    bfm = await reset_dut(dut)

    pattern = 0xCAFE_BABE if 32 == 32 else 0xDEAD_BEEF_CAFE_BABE
    wres = await bfm.write(REG_SCRATCH, pattern)
    assert wres.resp == HRESP_OKAY

    rres = await bfm.read(REG_SCRATCH)
    assert rres.resp == HRESP_OKAY
    assert rres.rdata == pattern

    # Overwrite byte 1 with 0x5A using HSIZE=0 (8-bit transfer)
    w_byte = await bfm.write(REG_SCRATCH + 1, 0x0000_5A00, size=0)
    assert w_byte.resp == HRESP_OKAY
    r_after = await bfm.read(REG_SCRATCH)
    expected = (pattern & ~0x0000_FF00) | 0x0000_5A00
    assert r_after.rdata == expected, f"Expected {expected:#x}, got {r_after.rdata:#x}"


@cocotb.test()
async def test_core_enable_and_sw_reset(dut) -> None:
    """Verify CTRL.ENABLE advances core tick counter and CTRL.SW_RST clears it."""
    bfm = await reset_dut(dut)

    # Enable core
    assert (await bfm.write(REG_CTRL, 0x1)).resp == HRESP_OKAY
    await ClockCycles(dut.clk_i, 10)

    stat1 = await bfm.read(REG_STATUS)
    assert stat1.resp == HRESP_OKAY
    assert (stat1.rdata & 0x1) == 1, "STATUS.BUSY should be 1 when enabled"
    ticks1 = (stat1.rdata >> 16) & 0xFFFF
    assert ticks1 >= 8, f"Expected tick counter to advance, got {ticks1}"

    # Disable + SW reset pulse
    assert (await bfm.write(REG_CTRL, 0x2)).resp == HRESP_OKAY
    stat2 = await bfm.read(REG_STATUS)
    assert (stat2.rdata & 0x1) == 0, "STATUS.BUSY should clear when disabled"
    assert ((stat2.rdata >> 16) & 0xFFFF) == 0, "SW_RST should clear tick counter"


@cocotb.test()
async def test_ahb5_error_responses(dut) -> None:
    """Verify AHB5 2-cycle ERROR response on invalid address and RO register write."""
    bfm = await reset_dut(dut)

    # Write to read-only ID register
    ro_write = await bfm.write(REG_ID, 0x1234_5678)
    assert ro_write.resp == HRESP_ERROR

    # Access unmapped address
    unmapped = await bfm.read(REG_STRIDE * 32)
    assert unmapped.resp == HRESP_ERROR

    # Unaligned 32-bit transfer (HSIZE=2, addr[1:0] != 0)
    unaligned = await bfm.read(REG_SCRATCH + 1, size=2)
    assert unaligned.resp == HRESP_ERROR

    # Ensure subordinate recovers cleanly after ERROR
    ok = await bfm.read(REG_ID)
    assert ok.resp == HRESP_OKAY
    assert (ok.rdata & 0xFFFF_FFFF) == 0x5649_5001


@cocotb.test()
async def test_randomized_scratch_stress(dut) -> None:
    """Randomized write/readback stress test on SCRATCH register."""
    bfm = await reset_dut(dut)
    rng = random.Random(42)

    for _ in range(32):
        val = rng.getrandbits(32) & DATA_MASK
        assert (await bfm.write(REG_SCRATCH, val)).resp == HRESP_OKAY
        r = await bfm.read(REG_SCRATCH)
        assert r.resp == HRESP_OKAY
        assert r.rdata == val
