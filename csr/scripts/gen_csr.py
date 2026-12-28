#!/usr/bin/env python3
"""PeakRDL automation wrapper for pio.

Compiles csr/pio.rdl into:
  - csr/generated/rtl/       : PeakRDL SystemVerilog regblock (pio_csr + pkg)
  - csr/generated/include/   : C firmware header (ingested by Doxygen + Breathe)
  - csr/generated/docs/      : Markdown / HTML register map tables
"""

from __future__ import annotations

import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
RDL_FILE = ROOT / "csr" / "pio.rdl"
GEN_DIR = ROOT / "csr" / "generated"


def run_step(cmd: list[str], label: str) -> None:
    print(f"[peakrdl] {label}: {' '.join(cmd)}")
    subprocess.run(cmd, check=True)


def main() -> int:
    if shutil.which("peakrdl") is None:
        print(
            "Error: 'peakrdl' CLI not found in PATH. Run via `make ENV=docker csr` "
            "or install peakrdl + plugins.",
            file=sys.stderr,
        )
        return 1

    (GEN_DIR / "rtl").mkdir(parents=True, exist_ok=True)
    (GEN_DIR / "include").mkdir(parents=True, exist_ok=True)
    (GEN_DIR / "docs").mkdir(parents=True, exist_ok=True)

    run_step(
        [
            "peakrdl",
            "regblock",
            str(RDL_FILE),
            "-o",
            str(GEN_DIR / "rtl"),
            "--cpuif",
            "passthrough",
            "--module-name",
            "pio_csr",
            "--package-name",
            "pio_csr_pkg",
            "--default-reset",
            "arst_n",
            "--addr-width",
            "12",
            "--err-if-bad-addr",
            "--hwif-report",
        ],
        "SystemVerilog regblock",
    )
    run_step(
        [
            "peakrdl",
            "c-header",
            str(RDL_FILE),
            "-o",
            str(GEN_DIR / "include" / "pio_regs.h"),
        ],
        "C firmware header (for Doxygen + Breathe)",
    )
    run_step(
        [
            "peakrdl",
            "markdown",
            str(RDL_FILE),
            "-o",
            str(GEN_DIR / "docs" / "pio_regs.md"),
        ],
        "Markdown register documentation",
    )
    run_step(
        [
            "peakrdl",
            "html",
            str(RDL_FILE),
            "-o",
            str(GEN_DIR / "docs" / "html"),
        ],
        "HTML register documentation",
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
