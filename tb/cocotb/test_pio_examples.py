"""End-to-end cocotb tests for 5 real pioasm-assembled RP2350 PIO example programs."""

from __future__ import annotations

import json
import sys
from pathlib import Path

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, Event, ReadOnly, RisingEdge

ROOT = Path(__file__).resolve().parents[2]
PROG_DIR = ROOT / "tb" / "programs" / "generated"

sys.path.insert(0, str(ROOT / "tb" / "model"))
sys.path.insert(0, str(ROOT / "tb" / "cocotb" / "monitors"))

from bus_bfm import RESP_OKAY as HRESP_OKAY
from bus_bfm import make_bfm
from pio_model import (
    REG_CTRL,
    REG_FLEVEL,
    REG_INPUT_SYNC_BYPASS,
    REG_IRQ,
    REG_IRQ0_INTE,
    REG_INSTR_MEM0,
    REG_RXF0,
    REG_RXF0_PUTGET0,
    REG_TXF0,
    SM_OFF_CLKDIV,
    SM_OFF_EXECCTRL,
    SM_OFF_INSTR,
    SM_OFF_PINCTRL,
    SM_OFF_SHIFTCTRL,
    enc_jmp,
    enc_set,
    reg_sm,
)
from pio_monitors import decode_ws2812, i2c_slave_responder, spi_slave_responder


def load_pioasm_json(json_name: str, prog_name: str | None = None) -> dict:
    """Load a program entry emitted by `pioasm -o json`."""
    data = json.loads((PROG_DIR / json_name).read_text(encoding="utf-8"))
    progs = data["programs"]
    if prog_name is None:
        return progs[0]
    for p in progs:
        if p["name"] == prog_name:
            return p
    raise KeyError(f"Program {prog_name!r} not found in {json_name}")


def relocate_instructions(prog: dict, origin: int) -> list[int]:
    """Relocate JMP targets by `origin` (same logic as pico-sdk `pio_add_program`)."""
    out: list[int] = []
    for entry in prog["instructions"]:
        word = int(entry["hex"], 16)
        if ((word >> 13) & 0x7) == 0:  # OP_JMP
            target = (word & 0x1F) + origin
            word = (word & ~0x1F) | (target & 0x1F)
        out.append(word)
    return out


async def write_program(bfm: Ahb5ManagerBFM, prog: dict, origin: int = 0) -> tuple[int, int]:
    """Load relocated pioasm program into INSTR_MEM and return (wrap_bottom, wrap_top)."""
    words = relocate_instructions(prog, origin)
    for i, w in enumerate(words):
        res = await bfm.write(REG_INSTR_MEM0 + 4 * (origin + i), w)
        assert res.resp == HRESP_OKAY
    return origin + prog["wrapTarget"], origin + prog["wrap"]


async def reset_dut(dut) -> Ahb5ManagerBFM:
    cocotb.start_soon(Clock(dut.clk_i, 10.0, unit="ns").start())
    bfm = make_bfm(dut)
    bfm.drive_idle()
    dut.gpio_in_i.value = 0
    dut.rst_ni.value = 0
    await ClockCycles(dut.clk_i, 4)
    dut.rst_ni.value = 1
    await RisingEdge(dut.clk_i)
    return bfm


def pack_execctrl(
    *,
    side_en: int = 0,
    side_pindir: int = 0,
    jmp_pin: int = 0,
    wrap_top: int = 31,
    wrap_bottom: int = 0,
) -> int:
    return (
        ((side_en & 1) << 30)
        | ((side_pindir & 1) << 29)
        | ((jmp_pin & 0x1F) << 24)
        | ((wrap_top & 0x1F) << 12)
        | ((wrap_bottom & 0x1F) << 7)
    )


def pack_shiftctrl(
    *,
    fjoin_tx: int = 0,
    pull_thresh: int = 0,
    push_thresh: int = 0,
    out_shiftdir: int = 1,
    in_shiftdir: int = 1,
    autopull: int = 0,
    autopush: int = 0,
    fjoin_rx_put: int = 0,
    in_count: int = 0,
) -> int:
    return (
        ((fjoin_tx & 1) << 30)
        | ((pull_thresh & 0x1F) << 25)
        | ((push_thresh & 0x1F) << 20)
        | ((out_shiftdir & 1) << 19)
        | ((in_shiftdir & 1) << 18)
        | ((autopull & 1) << 17)
        | ((autopush & 1) << 16)
        | ((fjoin_rx_put & 1) << 15)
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
# 1. WS2812B LED Driver (pioasm ws2812.pio)
# -----------------------------------------------------------------------------
@cocotb.test()
async def test_example_ws2812(dut) -> None:
    """Assemble ws2812.pio, transmit 24-bit GRB pixels, verify bit values & T1/T2/T3 timing."""
    bfm = await reset_dut(dut)
    prog = load_pioasm_json("ws2812.json", "ws2812")
    wb, wt = await write_program(bfm, prog, origin=0)

    pin = 2
    await bfm.write(reg_sm(0, SM_OFF_PINCTRL), pack_pinctrl(sideset_count=1, sideset_base=pin))
    await bfm.write(reg_sm(0, SM_OFF_EXECCTRL), pack_execctrl(wrap_top=wt, wrap_bottom=wb))
    await bfm.write(
        reg_sm(0, SM_OFF_SHIFTCTRL),
        pack_shiftctrl(fjoin_tx=1, out_shiftdir=0, autopull=1, pull_thresh=24),
    )
    await bfm.write(reg_sm(0, SM_OFF_CLKDIV), 1 << 16)

    pixel = 0xA5_3C_F0
    await bfm.write(REG_TXF0, pixel << 8)  # MSB-first 24-bit pixel left-aligned

    decoder = cocotb.start_soon(decode_ws2812(dut, pin=pin, num_bits=24, clkdiv=1))
    await bfm.write(REG_CTRL, 0x101)
    bits_val, pulses = await decoder

    assert bits_val == pixel, f"WS2812 decoded 0x{bits_val:06x}, expected 0x{pixel:06x}"
    # Verify exact cycle widths: T1=3, T2=3, T3=4 -> '1' has high=6, '0' has high=3
    for idx, (hi, _lo) in enumerate(pulses):
        expected_bit = (pixel >> (23 - idx)) & 1
        expected_hi = 6 if expected_bit else 3
        assert hi == expected_hi, f"bit {idx}: high={hi} cycles, expected {expected_hi}"


# -----------------------------------------------------------------------------
# 2. UART TX (SM0) <-> UART RX (SM1) Loopback (pioasm uart_loopback.pio)
# -----------------------------------------------------------------------------
@cocotb.test()
async def test_example_uart_tx_rx_loopback(dut) -> None:
    """Run pioasm uart_tx on SM0 and uart_rx on SM1 over a live GPIO loopback."""
    bfm = await reset_dut(dut)
    tx_prog = load_pioasm_json("uart_loopback.json", "uart_tx")
    rx_prog = load_pioasm_json("uart_loopback.json", "uart_rx")

    tx_wb, tx_wt = await write_program(bfm, tx_prog, origin=0)
    rx_off = len(tx_prog["instructions"])
    rx_wb, rx_wt = await write_program(bfm, rx_prog, origin=rx_off)

    # Bypass input synchronizer for clean loopback timing (or test with 2-FF sync; both work at 8 cyc/bit!)
    await bfm.write(REG_INPUT_SYNC_BYPASS, 0)

    # SM0: UART TX on GPIO 0 (out_base=0, sideset_base=0, optional 1-bit sideset)
    await bfm.write(reg_sm(0, SM_OFF_PINCTRL), pack_pinctrl(
        sideset_count=2, out_count=1, sideset_base=0, out_base=0,
    ))
    await bfm.write(reg_sm(0, SM_OFF_EXECCTRL), pack_execctrl(side_en=1, wrap_top=tx_wt, wrap_bottom=tx_wb))
    await bfm.write(reg_sm(0, SM_OFF_SHIFTCTRL), pack_shiftctrl(out_shiftdir=1))
    await bfm.write(reg_sm(0, SM_OFF_CLKDIV), (2 << 16) | (128 << 8))  # fractional 2.5!

    # SM1: UART RX on GPIO 0 (in_base=0, jmp_pin=0)
    await bfm.write(reg_sm(1, SM_OFF_PINCTRL), pack_pinctrl(in_base=0))
    await bfm.write(reg_sm(1, SM_OFF_EXECCTRL), pack_execctrl(jmp_pin=0, wrap_top=rx_wt, wrap_bottom=rx_wb))
    await bfm.write(reg_sm(1, SM_OFF_SHIFTCTRL), pack_shiftctrl(in_shiftdir=1))
    await bfm.write(reg_sm(1, SM_OFF_CLKDIV), (2 << 16) | (128 << 8))
    await bfm.write(reg_sm(1, SM_OFF_INSTR), enc_jmp(0, rx_off))

    # Drive idle-high on GPIO0 before enabling RX so RX doesn't false-trigger on 0
    dut.gpio_in_i.value = 1
    await bfm.write(reg_sm(0, SM_OFF_PINCTRL), pack_pinctrl(
        sideset_count=2, set_count=1, out_count=1, sideset_base=0, set_base=0, out_base=0,
    ))
    await bfm.write(reg_sm(0, SM_OFF_INSTR), enc_set(0, 1))
    await ClockCycles(dut.clk_i, 4)

    # Background wire connecting SM0 gpio_out_o[0] -> dut.gpio_in_i[0]
    stop = Event()

    async def loopback_wire() -> None:
        while not stop.is_set():
            await RisingEdge(dut.clk_i)
            await ReadOnly()
            tx_bit = int(dut.gpio_out_o.value) & 1
            await RisingEdge(dut.clk_i)
            dut.gpio_in_i.value = tx_bit

    wire_task = cocotb.start_soon(loopback_wire())

    # Start both SMs in lockstep
    await bfm.write(REG_CTRL, 0x0303)
    await ClockCycles(dut.clk_i, 10)

    payload = [0x50, 0x49, 0x4F, 0x32]  # "PIO2"
    for b in payload:
        await bfm.write(REG_TXF0, b)

    # Wait until SM1 RX FIFO has all 4 bytes
    for _ in range(1500):
        await ClockCycles(dut.clk_i, 10)
        rx1_lvl = ((await bfm.read(REG_FLEVEL)).rdata >> 12) & 0xF
        if rx1_lvl == len(payload):
            break

    stop.set()
    await wire_task

    rx_bytes = []
    for _ in payload:
        # 8 bits shifted right into 32-bit ISR occupy bits [31:24]
        word = (await bfm.read(REG_RXF0 + 4)).rdata
        rx_bytes.append((word >> 24) & 0xFF)

    assert rx_bytes == payload, f"UART loopback got {rx_bytes}, expected {payload}"
    assert (await bfm.read(REG_IRQ)).rdata == 0, "Unexpected UART framing error IRQ"


# -----------------------------------------------------------------------------
# 3. Full-Duplex SPI Master Mode 0 (pioasm spi_cpha0.pio)
# -----------------------------------------------------------------------------
@cocotb.test()
async def test_example_spi_cpha0(dut) -> None:
    """Run pioasm spi_cpha0 against an independent SPI Mode 0 slave responder."""
    bfm = await reset_dut(dut)
    prog = load_pioasm_json("spi_cpha0.json", "spi_cpha0")
    wb, wt = await write_program(bfm, prog, origin=0)

    sck_pin, mosi_pin, miso_pin = 0, 1, 2
    await bfm.write(REG_INPUT_SYNC_BYPASS, 1 << miso_pin)
    await bfm.write(
        reg_sm(0, SM_OFF_PINCTRL),
        pack_pinctrl(
            sideset_count=1, out_count=1, sideset_base=sck_pin, out_base=mosi_pin, in_base=miso_pin,
        ),
    )
    await bfm.write(reg_sm(0, SM_OFF_EXECCTRL), pack_execctrl(wrap_top=wt, wrap_bottom=wb))
    await bfm.write(
        reg_sm(0, SM_OFF_SHIFTCTRL),
        pack_shiftctrl(
            out_shiftdir=0, in_shiftdir=0, autopull=1, autopush=1, pull_thresh=8, push_thresh=8,
        ),
    )
    await bfm.write(reg_sm(0, SM_OFF_CLKDIV), 2 << 16)

    master_tx = [0xA5, 0x3C, 0xF0, 0x0F]
    slave_tx = [0x5A, 0xC3, 0x12, 0x34]

    stop = Event()
    slave_task = cocotb.start_soon(
        spi_slave_responder(dut, sck_pin, mosi_pin, miso_pin, slave_tx, stop)
    )

    for b in master_tx:
        await bfm.write(REG_TXF0, b << 24)  # MSB-first 8-bit left-aligned

    await bfm.write(REG_CTRL, 0x101)

    for _ in range(200):
        await ClockCycles(dut.clk_i, 10)
        if (((await bfm.read(REG_FLEVEL)).rdata >> 4) & 0xF) == len(master_tx):
            break

    stop.set()
    slave_rx = await slave_task
    await RisingEdge(dut.clk_i)

    master_rx = [(await bfm.read(REG_RXF0)).rdata & 0xFF for _ in master_tx]
    assert slave_rx == master_tx, f"SPI MOSI mismatch: slave got {slave_rx}, expected {master_tx}"
    assert master_rx == slave_tx, f"SPI MISO mismatch: master got {master_rx}, expected {slave_tx}"


# -----------------------------------------------------------------------------
# 4. Open-Drain I2C Master via PINDIRS + OUT EXEC (pioasm i2c_master.pio)
# -----------------------------------------------------------------------------
@cocotb.test()
async def test_example_i2c_master(dut) -> None:
    """Run pioasm i2c_master (open-drain PINDIRS + OUT EXEC) against an I2C slave model."""
    bfm = await reset_dut(dut)
    prog = load_pioasm_json("i2c_master.json", "i2c_master")
    wb, wt = await write_program(bfm, prog, origin=0)

    sda_pin, scl_pin = 0, 1
    await bfm.write(REG_INPUT_SYNC_BYPASS, (1 << sda_pin) | (1 << scl_pin))
    await bfm.write(
        reg_sm(0, SM_OFF_PINCTRL),
        pack_pinctrl(
            sideset_count=2,
            set_count=1,
            out_count=1,
            sideset_base=scl_pin,
            set_base=sda_pin,
            out_base=sda_pin,
            in_base=sda_pin,
        ),
    )
    await bfm.write(
        reg_sm(0, SM_OFF_EXECCTRL),
        pack_execctrl(side_en=1, side_pindir=1, wrap_top=wt, wrap_bottom=wb),
    )
    # Autopull 9 bits? Here i2c_master.pio uses bit15=1 -> out exec,16 or bit15=0 -> 8 data bits.
    # Use manual/autopull 16-bit MSB-first!
    await bfm.write(
        reg_sm(0, SM_OFF_SHIFTCTRL),
        pack_shiftctrl(out_shiftdir=0, in_shiftdir=0, autopull=1, pull_thresh=16),
    )
    await bfm.write(reg_sm(0, SM_OFF_CLKDIV), 1 << 16)
    await bfm.write(reg_sm(0, SM_OFF_INSTR), enc_jmp(0, wb))  # Start at entry_point

    stop = Event()
    slave_addr = 0x50
    slave_task = cocotb.start_soon(
        i2c_slave_responder(dut, sda_pin, scl_pin, slave_addr, stop)
    )

    # Helper to push a 16-bit command into MSB-first OSR (wait if TX FIFO is full)
    async def push_cmd16(val16: int) -> None:
        while ((await bfm.read(REG_FLEVEL)).rdata & 0xF) >= 4:
            await ClockCycles(dut.clk_i, 2)
        await bfm.write(REG_TXF0, (val16 & 0xFFFF) << 16)

    # Inline EXEC helper: bit 15 = 1 (triggers `do_exec`), followed by the 16-bit instruction
    async def push_exec(instr16: int) -> None:
        await push_cmd16(0x8000)
        await push_cmd16(instr16)

    # Data byte helper: bit 15 = 0, bits [14:7] = ~byte (because pindir=1 drives low, 0=high!)
    async def push_i2c_byte(b: int) -> None:
        inv_b = (~b) & 0xFF
        await push_cmd16(inv_b << 7)

    # Enable SM0 first so it drains TX FIFO as we feed START + addr + data + STOP
    await bfm.write(REG_CTRL, 0x101)

    # START: pull SDA low while SCL is high (pindir_sda=1, side_scl=0), then pull SCL low (side_scl=1)
    await push_exec(enc_set(4, 1, delay=7, side=0, side_bits=1, side_opt=True))
    await push_exec(enc_set(4, 1, delay=7, side=1, side_bits=1, side_opt=True))

    # Send 7-bit address + W(0), then two data bytes [0xAB, 0xCD]
    await push_i2c_byte((slave_addr << 1) | 0)
    await push_i2c_byte(0xAB)
    await push_i2c_byte(0xCD)

    # Wait for all 3 ACK bits in RX FIFO
    for _ in range(400):
        await ClockCycles(dut.clk_i, 10)
        if (((await bfm.read(REG_FLEVEL)).rdata >> 4) & 0xF) == 3:
            break

    # STOP: pull SDA low while SCL low, release SCL high, then release SDA high while SCL high
    await push_exec(enc_set(4, 1, delay=7, side=1, side_bits=1, side_opt=True))
    await push_exec(enc_set(4, 1, delay=7, side=0, side_bits=1, side_opt=True))
    await push_exec(enc_set(4, 0, delay=7, side=0, side_bits=1, side_opt=True))
    await ClockCycles(dut.clk_i, 80)

    stop.set()
    slave_rx = await slave_task
    await RisingEdge(dut.clk_i)

    acks = [(await bfm.read(REG_RXF0)).rdata & 1 for _ in range(3)]
    assert acks == [0, 0, 0], f"Expected all I2C ACKs (0), got {acks}"
    assert slave_rx == [0xAB, 0xCD], f"I2C slave received {slave_rx}, expected [0xAB, 0xCD]"


# -----------------------------------------------------------------------------
# 5. RP2350 v1 Feature Demo (pioasm rp2350_v1_demo.pio)
# -----------------------------------------------------------------------------
@cocotb.test()
async def test_example_rp2350_v1_rxfifo_capture(dut) -> None:
    """Run .pio_version 1 rxfifo_capture: WAIT 1 JMPPIN, IN_COUNT, MOV rxfifo[y], MOV PINDIRS."""
    bfm = await reset_dut(dut)
    prog = load_pioasm_json("rp2350_v1_demo.json", "rxfifo_capture")
    assert prog["pioVersion"] == 1
    wb, wt = await write_program(bfm, prog, origin=0)

    jmp_pin = 10
    await bfm.write(REG_INPUT_SYNC_BYPASS, 0xFFFF_FFFF)
    await bfm.write(
        reg_sm(0, SM_OFF_PINCTRL),
        pack_pinctrl(in_base=0, out_base=16, out_count=4),
    )
    await bfm.write(
        reg_sm(0, SM_OFF_EXECCTRL),
        pack_execctrl(jmp_pin=jmp_pin, wrap_top=wt, wrap_bottom=wb),
    )
    await bfm.write(
        reg_sm(0, SM_OFF_SHIFTCTRL),
        pack_shiftctrl(fjoin_rx_put=1, in_count=6),
    )
    await bfm.write(reg_sm(0, SM_OFF_CLKDIV), 1 << 16)
    await bfm.write(REG_IRQ0_INTE, 1 << 8)  # Enable IRQ0 for SM IRQ flag 0

    # Preload X = 0x5 (will be driven onto GPIO[19:16] pindirs via `mov pindirs, x`)
    await bfm.write(reg_sm(0, SM_OFF_INSTR), enc_set(1, 5))
    await ClockCycles(dut.clk_i, 2)

    await bfm.write(REG_CTRL, 0x101)
    await ClockCycles(dut.clk_i, 4)
    assert int(dut.irq_o.value) == 0  # Stalled on WAIT 1 JMPPIN

    # Drive 0xFF on low pins + trigger on JMP_PIN=10 -> IN_COUNT=6 masks 0xFF -> 0x3F
    dut.gpio_in_i.value = (1 << jmp_pin) | 0xFF
    await ClockCycles(dut.clk_i, 25)

    assert (int(dut.irq_o.value) & 1) == 1
    assert ((int(dut.gpio_oe_o.value) >> 16) & 0xF) == 0x5
    for slot in range(4):
        got = (await bfm.read(REG_RXF0_PUTGET0 + 4 * slot)).rdata
        assert got == 0x3F, f"slot {slot}: got 0x{got:08x}, expected 0x3F (masked by IN_COUNT=6)"
