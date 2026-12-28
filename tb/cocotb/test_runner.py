"""Pytest runner invoking cocotb + Verilator for moha:periph:pio (`BUS=ahb5`, ...)."""

from __future__ import annotations

import os
from pathlib import Path

try:
    from cocotb_tools.runner import get_runner
except ImportError:  # cocotb < 2.0 compatibility
    from cocotb.runner import get_runner

ROOT = Path(__file__).resolve().parents[2]


def _read_filelist(filelist: Path) -> list[Path]:
    """Recursively expand a SystemVerilog filelist (supports `-f <sublist>`)."""
    sources: list[Path] = []
    for raw in filelist.read_text(encoding="utf-8").splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        if line.startswith("-f "):
            sub = line[3:].strip()
            sources.extend(_read_filelist(ROOT / sub))
        else:
            sources.append(ROOT / line)
    return sources


def test_pio_sim() -> None:
    """Build and run cocotb regression for `pio_<BUS>_top`."""
    bus = os.getenv("BUS", "ahb5").lower()
    sim = os.getenv("SIM", "verilator")
    waves = os.getenv("WAVES", "0") == "1"
    toplevel = f"pio_{bus}_top"
    filelist = ROOT / "lint" / f"bus_{bus}.f"

    runner = get_runner(sim)
    build_args = []
    if sim == "verilator":
        build_args = [
            "-Wall",
            "--timing",
            "--assert",
            str(ROOT / "lint" / "verilator.vlt"),
            "--trace-fst" if waves else "--trace-structs",
        ]

    runner.build(
        sources=_read_filelist(filelist),
        hdl_toplevel=toplevel,
        build_dir=ROOT / "build" / f"sim_build_{bus}",
        build_args=build_args,
        always=True,
    )
    runner.test(
        hdl_toplevel=toplevel,
        test_module="test_pio,test_pio_examples",
        test_dir=ROOT / "tb" / "cocotb",
        waves=waves,
        extra_env={"BUS": bus},
    )
