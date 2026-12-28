#!/usr/bin/env python3
"""Generate SVG hardware block symbols for ahb5_pio.

Uses `symbolator` if installed in PATH; otherwise renders a clean,
SystemVerilog-aware Symbolator-style SVG block diagram directly with zero
external GUI/Cairo dependencies.
"""

from __future__ import annotations

import html
import re
import shutil
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
OUT_DIR = ROOT / "docs" / "source" / "_static" / "diagrams"

TARGETS = [
    ROOT / "rtl" / "bus" / "pio_ahb5_top.sv",
    ROOT / "rtl" / "bus" / "pio_ahb5_if.sv",
    ROOT / "rtl" / "bus" / "pio_axil_top.sv",
    ROOT / "rtl" / "bus" / "pio_axil_if.sv",
    ROOT / "rtl" / "pio_subsys.sv",
    ROOT / "rtl" / "pio_atomic_if.sv",
    ROOT / "rtl" / "pio_core.sv",
    ROOT / "rtl" / "pio_sm.sv",
    ROOT / "rtl" / "pio_fifo.sv",
    ROOT / "rtl" / "pio_clkdiv.sv",
    ROOT / "rtl" / "pio_imem.sv",
    ROOT / "fpga" / "zynq7000" / "pio_zynq_ahb5_wrapper.sv",
    ROOT / "fpga" / "zynq7000" / "pio_zynq_ahb5_bist.sv",
    ROOT / "fpga" / "zynq7000" / "pio_zynq_axil_wrapper.sv",
    ROOT / "fpga" / "zynq7000" / "pio_zynq_axil_bist.sv",
]

MODULE_RE = re.compile(r"\bmodule\s+([a-zA-Z_]\w*)\b")
PORT_RE = re.compile(
    r"^\s*(input|output|inout)\s+"
    r"((?:logic|wire|reg|[a-zA-Z_]\w*)(?:\s*\[[^\]]+\])*)\s+"
    r"([a-zA-Z_]\w*)",
    re.MULTILINE,
)


def _render_builtin_svg(sv_file: Path, out_svg: Path) -> None:
    src = sv_file.read_text(encoding="utf-8", errors="replace")
    m = MODULE_RE.search(src)
    mod_name = m.group(1) if m else sv_file.stem

    header_end = src.find(");")
    header = src[: header_end + 2] if header_end != -1 else src

    inputs: list[tuple[str, str]] = []
    outputs: list[tuple[str, str]] = []
    for pdir, ptype, pname in PORT_RE.findall(header):
        ptype_clean = " ".join(ptype.split()).replace("logic ", "").replace("logic", "1b")
        if pdir == "input":
            inputs.append((pname, ptype_clean))
        else:
            outputs.append((pname, ptype_clean))

    rows = max(len(inputs), len(outputs), 1)
    row_h = 24
    pad_top = 46
    pad_bot = 20
    box_h = pad_top + rows * row_h + pad_bot
    box_w = 340
    pin_len = 40
    svg_w = box_w + 2 * pin_len + 180
    svg_h = box_h + 40
    bx = (svg_w - box_w) // 2
    by = 20

    parts = [
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{svg_w}" height="{svg_h}" '
        f'viewBox="0 0 {svg_w} {svg_h}" font-family="monospace" font-size="12">',
        f'  <rect x="{bx}" y="{by}" width="{box_w}" height="{box_h}" rx="6" '
        'fill="#f8fafc" stroke="#1e293b" stroke-width="2"/>',
        f'  <rect x="{bx}" y="{by}" width="{box_w}" height="32" rx="6" fill="#0f172a"/>',
        f'  <text x="{bx + box_w // 2}" y="{by + 21}" text-anchor="middle" '
        f'fill="#f8fafc" font-weight="bold" font-size="14">{html.escape(mod_name)}</text>',
    ]

    for idx, (pname, ptype) in enumerate(inputs):
        y = by + pad_top + idx * row_h
        is_bus = "[" in ptype
        sw = 2.5 if is_bus else 1.5
        parts.append(
            f'  <line x1="{bx - pin_len}" y1="{y}" x2="{bx}" y2="{y}" '
            f'stroke="#0284c7" stroke-width="{sw}"/>'
        )
        parts.append(
            f'  <text x="{bx + 8}" y="{y + 4}" text-anchor="start" fill="#0f172a">'
            f"{html.escape(pname)}</text>"
        )
        parts.append(
            f'  <text x="{bx - pin_len - 6}" y="{y + 4}" text-anchor="end" '
            f'fill="#64748b" font-size="10">{html.escape(ptype)}</text>'
        )

    for idx, (pname, ptype) in enumerate(outputs):
        y = by + pad_top + idx * row_h
        is_bus = "[" in ptype
        sw = 2.5 if is_bus else 1.5
        rx = bx + box_w
        parts.append(
            f'  <line x1="{rx}" y1="{y}" x2="{rx + pin_len}" y2="{y}" '
            f'stroke="#059669" stroke-width="{sw}"/>'
        )
        parts.append(
            f'  <text x="{rx - 8}" y="{y + 4}" text-anchor="end" fill="#0f172a">'
            f"{html.escape(pname)}</text>"
        )
        parts.append(
            f'  <text x="{rx + pin_len + 6}" y="{y + 4}" text-anchor="start" '
            f'fill="#64748b" font-size="10">{html.escape(ptype)}</text>'
        )

    parts.append("</svg>\n")
    out_svg.write_text("\n".join(parts), encoding="utf-8")


def main() -> int:
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    symbolator = shutil.which("symbolator")

    for sv_file in TARGETS:
        if not sv_file.exists():
            continue
        out_svg = OUT_DIR / f"{sv_file.stem}.svg"
        if symbolator is not None:
            cmd = [
                symbolator,
                "-i",
                str(sv_file),
                "-o",
                str(OUT_DIR),
                "-f",
                "svg",
                "--title",
                "--transparent",
            ]
            res = subprocess.run(cmd, check=False)
            if res.returncode == 0 and out_svg.exists():
                print(f"[symbolator] Rendered {out_svg.name}")
                continue
        _render_builtin_svg(sv_file, out_svg)
        print(f"[diagrams] Rendered {out_svg.name}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
