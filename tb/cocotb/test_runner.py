"""Pytest runner invoking cocotb + Verilator for ahb5_pio_top."""

from __future__ import annotations

import os
from pathlib import Path

try:
    from cocotb_tools.runner import get_runner
except ImportError:  # cocotb < 2.0 compatibility
    from cocotb.runner import get_runner

ROOT = Path(__file__).resolve().parents[2]


def _rtl_sources() -> list[Path]:
    """Read the single-source-of-truth SystemVerilog filelist."""
    filelist = ROOT / "lint" / "sv_filelist.f"
    sources: list[Path] = []
    for raw in filelist.read_text(encoding="utf-8").splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        sources.append(ROOT / line)
    return sources


def test_ahb5_pio_sim() -> None:
    """Build and run cocotb regression using Verilator (or SIM env override)."""
    sim = os.getenv("SIM", "verilator")
    waves = os.getenv("WAVES", "0") == "1"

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
        sources=_rtl_sources(),
        hdl_toplevel="ahb5_pio_top",
        build_dir=ROOT / "build" / "sim_build",
        build_args=build_args,
        always=True,
    )
    runner.test(
        hdl_toplevel="ahb5_pio_top",
        test_module="test_ahb5_pio,test_pio_examples",
        test_dir=ROOT / "tb" / "cocotb",
        waves=waves,
    )
