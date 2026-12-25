#!/usr/bin/env python3
"""Lightweight SystemVerilog-to-C++ Doxygen INPUT_FILTER.

Doxygen's native Verilog parser misses modern IEEE 1800 SystemVerilog constructs
(packages, logic ports, parameter lists, structs). This filter extracts `///`
docstrings, packages, modules, parameters, and ports into clean C++-like
declarations so Doxygen emits accurate XML for Sphinx + Breathe.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

MODULE_RE = re.compile(
    r"(?P<doc>(?:^\s*///.*\n)*)\s*module\s+(?P<name>[a-zA-Z_]\w*)\b",
    re.MULTILINE,
)
PACKAGE_RE = re.compile(
    r"(?P<doc>(?:^\s*///.*\n)*)\s*package\s+(?P<name>[a-zA-Z_]\w*)\s*;",
    re.MULTILINE,
)
PORT_RE = re.compile(
    r"(?P<doc>(?:^\s*///.*\n)*)\s*(?P<dir>input|output|inout)\s+"
    r"(?P<type>(?:logic|wire|reg|[a-zA-Z_]\w*)(?:\s*\[[^\]]+\])*)\s+"
    r"(?P<name>[a-zA-Z_]\w*)",
    re.MULTILINE,
)
PARAM_RE = re.compile(
    r"(?P<doc>(?:^\s*///.*\n)*)\s*(?:parameter|localparam)\s+"
    r"(?P<type>[^=;,\n]+?)\s+(?P<name>[A-Z][A-Z0-9_]*)\s*=\s*(?P<val>[^;,\n)]+)",
    re.MULTILINE,
)


def _clean_doc(doc_block: str) -> list[str]:
    return [line.strip() for line in doc_block.splitlines() if line.strip().startswith("///")]


def filter_sv(source: str, filename: str) -> str:
    out: list[str] = [f"/// @file {Path(filename).name}", ""]

    for pkg_match in PACKAGE_RE.finditer(source):
        pkg_name = pkg_match.group("name")
        out.extend(_clean_doc(pkg_match.group("doc")))
        out.append(f"namespace {pkg_name} {{")
        for p in PARAM_RE.finditer(source):
            for d in _clean_doc(p.group("doc")):
                out.append(f"  {d}")
            out.append(
                f"  constexpr auto {p.group('name')} = \"{p.group('val').strip()}\"; //!< {p.group('type').strip()}"
            )
        out.append(f"}} // namespace {pkg_name}")
        out.append("")

    for mod_match in MODULE_RE.finditer(source):
        mod_name = mod_match.group("name")
        out.extend(_clean_doc(mod_match.group("doc")))
        out.append(f"struct {mod_name} {{")
        # Limit parameter/port search to header region before first `endmodule`
        body = source[mod_match.end() :]
        end_idx = body.find("endmodule")
        if end_idx != -1:
            body = body[:end_idx]

        # Extract header (up to `);` ending port list)
        header_end = body.find(");")
        header = body[: header_end + 2] if header_end != -1 else body

        for p in PARAM_RE.finditer(header):
            for d in _clean_doc(p.group("doc")):
                out.append(f"  {d}")
            out.append(
                f"  static constexpr auto {p.group('name')} = \"{p.group('val').strip()}\"; //!< Parameter ({p.group('type').strip()})"
            )

        for port in PORT_RE.finditer(header):
            for d in _clean_doc(port.group("doc")):
                out.append(f"  {d}")
            pdir = port.group("dir")
            ptype = " ".join(port.group("type").split())
            pname = port.group("name")
            out.append(f"  int {pname}; //!< [{pdir}] {ptype}")

        out.append("};")
        out.append("")

    return "\n".join(out) + "\n"


def main() -> int:
    if len(sys.argv) < 2:
        return 1
    path = Path(sys.argv[1])
    text = path.read_text(encoding="utf-8", errors="replace")
    sys.stdout.write(filter_sv(text, str(path)))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
