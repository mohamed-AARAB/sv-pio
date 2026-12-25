"""Cycle-accurate AMBA 5 AHB Manager BFM for cocotb verification of ahb5_pio."""

from __future__ import annotations

from dataclasses import dataclass

import cocotb
from cocotb.triggers import RisingEdge


HTRANS_IDLE = 0b00
HTRANS_BUSY = 0b01
HTRANS_NONSEQ = 0b10
HTRANS_SEQ = 0b11

HRESP_OKAY = 0
HRESP_ERROR = 1


@dataclass
class Ahb5TxnResult:
    """Result of a single AMBA 5 AHB transfer."""

    rdata: int
    resp: int
    wait_cycles: int


class Ahb5ManagerBFM:
    """Minimal, spec-compliant AMBA 5 AHB single-transfer manager BFM."""

    def __init__(self, dut) -> None:
        self.dut = dut

    def drive_idle(self) -> None:
        """Drive an IDLE cycle onto the AHB5 subordinate ports."""
        self.dut.hsel_i.value = 0
        self.dut.htrans_i.value = HTRANS_IDLE
        self.dut.hready_i.value = 1
        self.dut.hwrite_i.value = 0
        self.dut.hsize_i.value = 0b010
        self.dut.hburst_i.value = 0b000
        self.dut.hprot_i.value = 0b0011
        self.dut.haddr_i.value = 0
        self.dut.hwdata_i.value = 0

    async def _wait_for_hreadyout(self, max_cycles: int = 64) -> tuple[int, int]:
        """Wait until HREADYOUT asserts; validates 2-cycle ERROR protocol."""
        waits = 0
        saw_err_cycle1 = False
        while True:
            await RisingEdge(self.dut.clk_i)
            hreadyout = int(self.dut.hreadyout_o.value)
            hresp = int(self.dut.hresp_o.value)

            if saw_err_cycle1:
                assert hresp == HRESP_ERROR and hreadyout == 1, (
                    "AHB5 protocol violation: cycle 2 of ERROR response must have "
                    f"HRESP=1 and HREADYOUT=1 (got HRESP={hresp}, HREADYOUT={hreadyout})."
                )
                return HRESP_ERROR, waits

            if hreadyout == 1:
                return hresp, waits

            if hresp == HRESP_ERROR:
                saw_err_cycle1 = True
                # Per AHB5 spec, manager cancels next transfer on ERROR cycle 1
                self.dut.hsel_i.value = 0
                self.dut.htrans_i.value = HTRANS_IDLE

            waits += 1
            if waits > max_cycles:
                raise TimeoutError(f"AHB5 subordinate stalled for >{max_cycles} cycles.")

    async def write(
        self,
        addr: int,
        data: int,
        size: int = 2,
    ) -> Ahb5TxnResult:
        """Execute a single AHB5 write transaction."""
        # Address phase
        self.dut.hsel_i.value = 1
        self.dut.htrans_i.value = HTRANS_NONSEQ
        self.dut.hready_i.value = int(self.dut.hreadyout_o.value)
        self.dut.hwrite_i.value = 1
        self.dut.hsize_i.value = size
        self.dut.hburst_i.value = 0
        self.dut.hprot_i.value = 0b0011
        self.dut.haddr_i.value = addr
        await RisingEdge(self.dut.clk_i)

        # Data phase (return address phase to IDLE)
        self.dut.hsel_i.value = 0
        self.dut.htrans_i.value = HTRANS_IDLE
        self.dut.hwrite_i.value = 0
        self.dut.hwdata_i.value = data

        resp, waits = await self._wait_for_hreadyout()
        return Ahb5TxnResult(rdata=0, resp=resp, wait_cycles=waits)

    async def read(
        self,
        addr: int,
        size: int = 2,
    ) -> Ahb5TxnResult:
        """Execute a single AHB5 read transaction."""
        # Address phase
        self.dut.hsel_i.value = 1
        self.dut.htrans_i.value = HTRANS_NONSEQ
        self.dut.hready_i.value = int(self.dut.hreadyout_o.value)
        self.dut.hwrite_i.value = 0
        self.dut.hsize_i.value = size
        self.dut.hburst_i.value = 0
        self.dut.hprot_i.value = 0b0011
        self.dut.haddr_i.value = addr
        await RisingEdge(self.dut.clk_i)

        # Data phase
        self.dut.hsel_i.value = 0
        self.dut.htrans_i.value = HTRANS_IDLE

        resp, waits = await self._wait_for_hreadyout()
        rdata = int(self.dut.hrdata_o.value)
        return Ahb5TxnResult(rdata=rdata, resp=resp, wait_cycles=waits)
