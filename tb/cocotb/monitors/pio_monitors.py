"""Async cocotb 2.1 protocol monitors and responders for RP2350 PIO verification."""

from __future__ import annotations

from typing import Any

import cocotb
from cocotb.triggers import Event, ReadOnly, RisingEdge


def _set_gpio_in_bit(dut: Any, pin: int, val: int) -> None:
    """Update a single bit of dut.gpio_in_i without disturbing other pins."""
    try:
        cur = int(dut.gpio_in_i.value)
    except ValueError:
        cur = 0
    if val:
        cur |= 1 << pin
    else:
        cur &= ~(1 << pin)
    dut.gpio_in_i.value = cur


async def decode_ws2812(
    dut: Any,
    pin: int,
    num_bits: int,
    clkdiv: int = 1,
    max_cycles: int = 5000,
) -> tuple[int, list[tuple[int, int]]]:
    """Measure WS2812B high/low pulse widths on `pin` and decode `num_bits` MSB-first.

    Args:
        dut: Top-level cocotb DUT handle exposing `clk_i` and `gpio_out_o`.
        pin: GPIO bit index carrying the WS2812B data stream.
        num_bits: Number of bits to decode.
        clkdiv: Integer PIO clock divider (used to threshold 0 vs 1 pulses).
        max_cycles: Maximum system clock cycles before raising TimeoutError.

    Returns:
        Tuple of `(bits_msb_first, [(high_cycles, low_cycles), ...])`.
    """
    cycles = 0
    bits_val = 0
    pulses: list[tuple[int, int]] = []

    # Threshold between WS2812 '0' (T1=3) and '1' (T1+T2=6) in system clocks
    high_threshold = 4.5 * clkdiv
    # Expected low duration for the final bit before reset idle
    final_low_target = 4 * clkdiv

    async def _sample_pin() -> int:
        nonlocal cycles
        if cycles >= max_cycles:
            raise TimeoutError(
                f"decode_ws2812 timed out after {max_cycles} cycles "
                f"(decoded {len(pulses)}/{num_bits} bits)."
            )
        await RisingEdge(dut.clk_i)
        await ReadOnly()
        cycles += 1
        return (int(dut.gpio_out_o.value) >> pin) & 1

    # Wait for initial rising edge
    level = await _sample_pin()
    while level == 0:
        level = await _sample_pin()

    for bit_idx in range(num_bits):
        high_cycles = 0
        while level == 1:
            high_cycles += 1
            level = await _sample_pin()

        low_cycles = 0
        is_last = bit_idx == (num_bits - 1)
        while level == 0:
            low_cycles += 1
            if is_last and low_cycles >= final_low_target:
                break
            level = await _sample_pin()

        bit = 1 if high_cycles >= high_threshold else 0
        bits_val = (bits_val << 1) | bit
        pulses.append((high_cycles, low_cycles))

    return bits_val, pulses


async def spi_slave_responder(
    dut: Any,
    sck_pin: int,
    mosi_pin: int,
    miso_pin: int,
    tx_bytes: list[int],
    stop_event: Event,
) -> list[int]:
    """SPI Mode 0 (CPOL=0, CPHA=0) slave responder.

    Drives `tx_bytes` MSB-first onto `miso_pin` of `dut.gpio_in_i` (presenting the
    initial bit before the first rising SCK and advancing on falling SCK) and
    samples `mosi_pin` from `dut.gpio_out_o` on rising SCK.

    Args:
        dut: Top-level cocotb DUT handle.
        sck_pin: GPIO index of SCK output from PIO.
        mosi_pin: GPIO index of MOSI output from PIO.
        miso_pin: GPIO index of MISO input to PIO.
        tx_bytes: Bytes to shift out on MISO (MSB-first); sends 0x00 once exhausted.
        stop_event: Event signaling the responder to stop and return received bytes.

    Returns:
        List of received MOSI bytes.
    """
    rx_bytes: list[int] = []
    rx_shift = 0
    rx_bit_count = 0

    tx_byte_idx = 0
    tx_bit_idx = 0  # 0..7 (MSB first)

    def _current_miso_bit() -> int:
        if tx_byte_idx < len(tx_bytes):
            return (tx_bytes[tx_byte_idx] >> (7 - tx_bit_idx)) & 1
        return 0

    prev_sck = 0

    while not stop_event.is_set():
        await RisingEdge(dut.clk_i)
        _set_gpio_in_bit(dut, miso_pin, _current_miso_bit())

        await ReadOnly()
        gpio_out = int(dut.gpio_out_o.value)
        sck = (gpio_out >> sck_pin) & 1
        mosi = (gpio_out >> mosi_pin) & 1

        if prev_sck == 0 and sck == 1:
            # Rising edge of SCK: sample MOSI
            rx_shift = ((rx_shift << 1) | mosi) & 0xFF
            rx_bit_count += 1
            if rx_bit_count == 8:
                rx_bytes.append(rx_shift)
                rx_shift = 0
                rx_bit_count = 0
        elif prev_sck == 1 and sck == 0:
            # Falling edge of SCK: advance to next MISO bit
            tx_bit_idx += 1
            if tx_bit_idx == 8:
                tx_bit_idx = 0
                tx_byte_idx += 1

        prev_sck = sck

    return rx_bytes


async def i2c_slave_responder(
    dut: Any,
    sda_pin: int,
    scl_pin: int,
    addr_7bit: int,
    stop_event: Event,
) -> list[int]:
    """Open-drain I2C slave responder for 7-bit write transactions.

    Models open-drain bus resolution where the master drives a line low when
    `((gpio_oe_o >> pin) & 1) == 1` and releases it high when `0`. Reflects the
    resolved `(sda, scl)` state back into `dut.gpio_in_i` and pulls `sda_pin` low
    during the 9th-clock ACK phase when the address matches `addr_7bit` and after
    each received data byte.

    Args:
        dut: Top-level cocotb DUT handle.
        sda_pin: GPIO index of SDA.
        scl_pin: GPIO index of SCL.
        addr_7bit: 7-bit I2C target address to acknowledge.
        stop_event: Event signaling the responder to stop and return received bytes.

    Returns:
        List of received data bytes.
    """
    rx_bytes: list[int] = []

    state = "IDLE"
    shift_reg = 0
    bit_count = 0
    slave_drive_sda_low = False

    sda = 1
    scl = 1
    prev_sda = 1
    prev_scl = 1

    while not stop_event.is_set():
        await RisingEdge(dut.clk_i)
        # Reflect resolved open-drain bus levels onto gpio_in_i
        _set_gpio_in_bit(dut, sda_pin, sda)
        _set_gpio_in_bit(dut, scl_pin, scl)

        await ReadOnly()
        gpio_oe = int(dut.gpio_oe_o.value)
        master_sda = 0 if ((gpio_oe >> sda_pin) & 1) else 1
        master_scl = 0 if ((gpio_oe >> scl_pin) & 1) else 1

        sda = 0 if (master_sda == 0 or slave_drive_sda_low) else 1
        scl = master_scl

        is_start = prev_scl == 1 and scl == 1 and prev_sda == 1 and sda == 0
        is_stop = prev_scl == 1 and scl == 1 and prev_sda == 0 and sda == 1
        scl_rising = prev_scl == 0 and scl == 1
        scl_falling = prev_scl == 1 and scl == 0

        if is_start:
            state = "ADDR"
            shift_reg = 0
            bit_count = 0
            slave_drive_sda_low = False
        elif is_stop:
            state = "IDLE"
            shift_reg = 0
            bit_count = 0
            slave_drive_sda_low = False
        elif state == "ADDR":
            if scl_rising:
                shift_reg = ((shift_reg << 1) | sda) & 0xFF
                bit_count += 1
            elif scl_falling and bit_count == 8:
                rx_addr = (shift_reg >> 1) & 0x7F
                rw_bit = shift_reg & 1
                if rx_addr == (addr_7bit & 0x7F) and rw_bit == 0:
                    slave_drive_sda_low = True
                    state = "ACK_ADDR"
                else:
                    slave_drive_sda_low = False
                    state = "IDLE"
        elif state == "ACK_ADDR":
            if scl_falling:
                slave_drive_sda_low = False
                shift_reg = 0
                bit_count = 0
                state = "DATA"
        elif state == "DATA":
            if scl_rising:
                shift_reg = ((shift_reg << 1) | sda) & 0xFF
                bit_count += 1
            elif scl_falling and bit_count == 8:
                rx_bytes.append(shift_reg)
                slave_drive_sda_low = True
                state = "ACK_DATA"
        elif state == "ACK_DATA":
            if scl_falling:
                slave_drive_sda_low = False
                shift_reg = 0
                bit_count = 0
                state = "DATA"

        prev_sda = sda
        prev_scl = scl

    return rx_bytes
