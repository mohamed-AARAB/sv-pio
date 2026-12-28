"""Bus-agnostic BFM factory for moha:periph:pio cocotb testbenches.

Selects the bus manager BFM based on the `BUS` environment variable
(default: `ahb5`). All BFMs expose a uniform async API:
  - `bus_name`: str (`"ahb5"`, `"axil"`, ...)
  - `drive_idle()`
  - `await read(addr, size=2)`  -> BusResult(rdata, hresp, cycles)
  - `await write(addr, wdata, size=2)` -> BusResult(rdata, hresp, cycles)
"""

from __future__ import annotations

import os
from typing import Any

from ahb5_bfm import HRESP_ERROR as RESP_ERROR
from ahb5_bfm import HRESP_OKAY as RESP_OKAY
from ahb5_bfm import Ahb5ManagerBFM
from axil_bfm import AxilManagerBFM


def make_bfm(dut: Any, bus: str | None = None) -> Any:
    """Instantiate the appropriate bus manager BFM for the active `BUS`."""
    selected = (bus or os.getenv("BUS", "ahb5")).lower()
    if selected == "ahb5":
        bfm = Ahb5ManagerBFM(dut)
        bfm.bus_name = "ahb5"
        return bfm
    if selected == "axil":
        bfm = AxilManagerBFM(dut)
        bfm.bus_name = "axil"
        return bfm
    raise ValueError(f"Unsupported BUS={selected!r} (supported: ahb5, axil)")


__all__ = ["RESP_OKAY", "RESP_ERROR", "make_bfm"]
