"""Pytest runner invoking cocotb + Verilator for ahb5_pio_top."""

from __future__ import annotations

import os
from pathlib import Path

try:
    from cocotb_tools.runner import get_runner
except ImportError:  # cocotb < 2.0 compatibility
    from cocotb.runner import get_runner

ROOT = Path(__file__).resolve().parents[2]
RTL_DIR = ROOT / "rtl"


def _rtl_sources() -> list[Path]:
    sources = [
        RTL_DIR / "ahb5_pio_pkg.sv",
        RTL_DIR / "prim" / "prim_clock_gating.sv",
        RTL_DIR / "prim" / "prim_rst_sync.sv",
        RTL_DIR / "prim" / "prim_cdc_2ff.sv",
        RTL_DIR / "prim" / "prim_sram_1p.sv",
        RTL_DIR / "ahb5_pio_ahb5.sv" if (RTL_DIR / "ahb5_pio_ahb5.sv").exists() else RTL_DIR / "ahb5_pio_ahb5_if.sv",
        RTL_DIR / "ahb5_pio_reg_top.sv",
        RTL_DIR / "ahb5_pio_core.sv",
        RTL_DIR / "ahb5_pio_top.sv",
    ]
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
        test_module="test_ahb5_pio",
        test_dir=ROOT / "tb" / "cocotb",
        waves=waves,
    )
