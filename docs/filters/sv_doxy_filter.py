#!/usr/bin/env python3
"""SystemVerilog-to-C++ Doxygen INPUT_FILTER for ahb5_pio.

Extracts `///` and `///<` docstrings, file-level `@brief`/`@details` headers,
packages, typedef enums/structs, modules, parameters, and ports into clean
C++-like declarations so Doxygen emits complete XML for Sphinx + Breathe.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

FILE_DOC_RE = re.compile(
    r"(?:^//[^\n]*\n)*((?:^\s*///[^\n]*\n)+)",
    re.MULTILINE,
)
MODULE_RE = re.compile(
    r"(?P<doc>(?:^\s*///.*\n)*)\s*module\s+(?P<name>[a-zA-Z_]\w*)\b",
    re.MULTILINE,
)
PACKAGE_RE = re.compile(
    r"(?P<doc>(?:^\s*///.*\n)*)\s*package\s+(?P<name>[a-zA-Z_]\w*)\s*;",
    re.MULTILINE,
)
PORT_RE = re.compile(
    r"(?P<doc>(?:^\s*///.*\n)*)"
    r"\s*(?P<dir>input|output|inout)\s+"
    r"(?P<type>(?:logic|wire|reg|[a-zA-Z_]\w*)(?:\s*\[[^\]]+\])*)\s+"
    r"(?P<name>[a-zA-Z_]\w*)"
    r"[^\n]*?(?:(?P<inline>///<[^\n]*))?$",
    re.MULTILINE,
)
PARAM_RE = re.compile(
    r"(?P<doc>(?:^\s*///.*\n)*)"
    r"\s*(?:parameter|localparam)\s+"
    r"(?P<type>[^=;,\n]+?)\s+(?P<name>[A-Z][A-Z0-9_]*)\s*=\s*(?P<val>[^;,\n)/]+)"
    r"[^\n]*?(?:(?P<inline>///<[^\n]*))?$",
    re.MULTILINE,
)
ENUM_RE = re.compile(
    r"(?P<doc>(?:^\s*///.*\n)*)\s*typedef\s+enum\b[^{]*\{(?P<body>[^}]*)\}\s*(?P<name>[a-zA-Z_]\w*)\s*;",
    re.MULTILINE | re.DOTALL,
)
STRUCT_RE = re.compile(
    r"(?P<doc>(?:^\s*///.*\n)*)\s*typedef\s+struct\s+packed\s*\{(?P<body>[^}]*)\}\s*(?P<name>[a-zA-Z_]\w*)\s*;",
    re.MULTILINE | re.DOTALL,
)


def _clean_doc(doc_block: str | None) -> list[str]:
    if not doc_block:
        return []
    return [ln.strip() for ln in doc_block.splitlines() if ln.strip().startswith("///")]


def _extract_file_brief(source: str) -> list[str]:
    m = FILE_DOC_RE.match(source)
    if not m:
        return []
    out = []
    for ln in _clean_doc(m.group(1)):
        if ln.startswith("/// @file"):
            continue
        out.append(ln)
    return out


def _clean_type(raw: str) -> str:
    return " ".join(raw.split()).replace("[", "_").replace("]", "").replace(":", "_").replace("-", "_")


def filter_sv(source: str, filename: str) -> str:
    out: list[str] = [f"/// @file {Path(filename).name}", ""]
    file_doc = _extract_file_brief(source)

    # 1. Packages
    for pkg_match in PACKAGE_RE.finditer(source):
        pkg_name = pkg_match.group("name")
        doc = _clean_doc(pkg_match.group("doc")) or file_doc
        out.extend(doc)
        out.append(f"namespace {pkg_name} {{")

        for p in PARAM_RE.finditer(source):
            for d in _clean_doc(p.group("doc")):
                out.append(f"  {d}")
            inline = f" {p.group('inline').strip()}" if p.group("inline") else ""
            out.append(f"  static constexpr int {p.group('name')} = 0;{inline}")

        for e in ENUM_RE.finditer(source):
            for d in _clean_doc(e.group("doc")):
                out.append(f"  {d}")
            out.append(f"  enum {e.group('name')} {{")
            for ln in e.group("body").splitlines():
                m_item = re.match(r"\s*([A-Z][A-Z0-9_]*)\s*=", ln)
                if m_item:
                    m_in = re.search(r"(///<.*)$", ln)
                    suf = f" {m_in.group(1).strip()}" if m_in else ""
                    out.append(f"    {m_item.group(1)},{suf}")
            out.append("  };")

        for s in STRUCT_RE.finditer(source):
            for d in _clean_doc(s.group("doc")):
                out.append(f"  {d}")
            out.append(f"  struct {s.group('name')} {{")
            for ln in s.group("body").splitlines():
                m_f = re.match(r"\s*(?:logic|[a-zA-Z_]\w*)(?:\s*\[[^\]]+\])*\s+([a-zA-Z_]\w*)\s*;", ln)
                if m_f:
                    m_in = re.search(r"(///<.*)$", ln)
                    suf = f" {m_in.group(1).strip()}" if m_in else ""
                    out.append(f"    int {m_f.group(1)};{suf}")
            out.append("  };")

        out.append("}")
        out.append("")

    # 2. Modules
    for mod_match in MODULE_RE.finditer(source):
        mod_name = mod_match.group("name")
        doc = _clean_doc(mod_match.group("doc")) or file_doc
        out.extend(doc)
        out.append(f"struct {mod_name} {{")

        header_start = mod_match.start()
        header_end = source.find(");", header_start)
        header = source[header_start : header_end + 2] if header_end != -1 else source[header_start:]

        for p in PARAM_RE.finditer(header):
            for d in _clean_doc(p.group("doc")):
                out.append(f"  {d}")
            inline = f" {p.group('inline').strip()}" if p.group("inline") else ""
            out.append(f"  static constexpr int {p.group('name')} = 0;{inline}")

        for pt in PORT_RE.finditer(header):
            for d in _clean_doc(pt.group("doc")):
                out.append(f"  {d}")
            pdir = pt.group("dir")
            ptype = " ".join(pt.group("type").split())
            pname = pt.group("name")
            inline = f" {pt.group('inline').strip()}" if pt.group("inline") else f" ///< [{pdir}] `{ptype}`"
            out.append(f"  int {pname};{inline}")

        out.append("};")
        out.append("")

    return "\n".join(out) + "\n"


def main() -> int:
    if len(sys.argv) < 2:
        return 1
    path = Path(sys.argv[1])
    sys.stdout.write(filter_sv(path.read_text(encoding="utf-8", errors="replace"), str(path)))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
