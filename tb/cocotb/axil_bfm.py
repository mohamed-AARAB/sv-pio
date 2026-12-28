"""Cycle-accurate AMBA 4 AXI4-Lite Manager BFM for cocotb verification of pio_axil_top."""

from __future__ import annotations

from dataclasses import dataclass

from cocotb.triggers import RisingEdge


RESP_OKAY = 0
RESP_ERROR = 1


@dataclass
class AxilResult:
    """Result of a single AMBA 4 AXI4-Lite transfer."""

    rdata: int
    resp: int
    wait_cycles: int


class AxilManagerBFM:
    """Minimal, spec-compliant AMBA 4 AXI4-Lite single-transfer manager BFM."""

    def __init__(self, dut) -> None:
        self.dut = dut

    def drive_idle(self) -> None:
        """Drive idle values onto all AXI4-Lite subordinate input ports."""
        self.dut.awaddr_i.value = 0
        self.dut.awprot_i.value = 0
        self.dut.awvalid_i.value = 0
        self.dut.wdata_i.value = 0
        self.dut.wstrb_i.value = 0
        self.dut.wvalid_i.value = 0
        self.dut.bready_i.value = 0
        self.dut.araddr_i.value = 0
        self.dut.arprot_i.value = 0
        self.dut.arvalid_i.value = 0
        self.dut.rready_i.value = 0

    @staticmethod
    def _calc_wstrb(addr: int, size: int) -> int:
        """Compute 4-bit AXI4-Lite write strobe from address and transfer size."""
        if size == 0:
            return (0x1 << (addr & 0x3)) & 0xF
        if size == 1:
            return (0x3 << (addr & 0x2)) & 0xF
        return 0xF

    async def write(
        self,
        addr: int,
        wdata: int,
        size: int = 2,
        wstrb: int | None = None,
        max_cycles: int = 64,
    ) -> AxilResult:
        """Execute a single AXI4-Lite write transaction."""
        strb = self._calc_wstrb(addr, size) if wstrb is None else (wstrb & 0xF)

        self.dut.awaddr_i.value = addr
        self.dut.awprot_i.value = 0
        self.dut.awvalid_i.value = 1
        self.dut.wdata_i.value = wdata & 0xFFFF_FFFF
        self.dut.wstrb_i.value = strb
        self.dut.wvalid_i.value = 1
        self.dut.bready_i.value = 1

        aw_done = False
        w_done = False
        cycles = 0

        # Wait for both AW and W handshakes
        while not (aw_done and w_done):
            await RisingEdge(self.dut.clk_i)
            if not aw_done and int(self.dut.awready_o.value) == 1:
                aw_done = True
                self.dut.awvalid_i.value = 0
            if not w_done and int(self.dut.wready_o.value) == 1:
                w_done = True
                self.dut.wvalid_i.value = 0
            cycles += 1
            if cycles > max_cycles:
                raise TimeoutError(f"AXI4-Lite AW/W handshake stalled for >{max_cycles} cycles.")

        # Wait for BVALID
        waits = 0
        while True:
            await RisingEdge(self.dut.clk_i)
            if int(self.dut.bvalid_o.value) == 1:
                bresp_raw = int(self.dut.bresp_o.value)
                self.dut.bready_i.value = 0
                resp = RESP_OKAY if bresp_raw == 0 else RESP_ERROR
                return AxilResult(rdata=0, resp=resp, wait_cycles=waits)
            waits += 1
            if waits > max_cycles:
                raise TimeoutError(f"AXI4-Lite BVALID stalled for >{max_cycles} cycles.")

    async def read(
        self,
        addr: int,
        size: int = 2,
        max_cycles: int = 64,
    ) -> AxilResult:
        """Execute a single AXI4-Lite read transaction."""
        _ = size  # AXI4-Lite reads are always full bus width (32-bit)
        self.dut.araddr_i.value = addr
        self.dut.arprot_i.value = 0
        self.dut.arvalid_i.value = 1
        self.dut.rready_i.value = 1

        # Wait for AR handshake
        cycles = 0
        while True:
            await RisingEdge(self.dut.clk_i)
            if int(self.dut.arready_o.value) == 1:
                self.dut.arvalid_i.value = 0
                break
            cycles += 1
            if cycles > max_cycles:
                raise TimeoutError(f"AXI4-Lite AR handshake stalled for >{max_cycles} cycles.")

        # Wait for RVALID
        waits = 0
        while True:
            await RisingEdge(self.dut.clk_i)
            if int(self.dut.rvalid_o.value) == 1:
                rdata = int(self.dut.rdata_o.value)
                rresp_raw = int(self.dut.rresp_o.value)
                self.dut.rready_i.value = 0
                resp = RESP_OKAY if rresp_raw == 0 else RESP_ERROR
                return AxilResult(rdata=rdata, resp=resp, wait_cycles=waits)
            waits += 1
            if waits > max_cycles:
                raise TimeoutError(f"AXI4-Lite RVALID stalled for >{max_cycles} cycles.")
