#!/usr/bin/env python3
"""Bundle an offload task prompt + selected repo files into a single Markdown file.

Usage:
    python3 scripts/make_offload.py -o build/offload/task.md \\
        --prompt-file build/offload/prompt.md \\
        --files rtl/bus/pio_ahb5_top.sv tb/cocotb/ahb5_bfm.py
"""

from __future__ import annotations

import argparse
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

EXT_LANG = {
    ".sv": "systemverilog",
    ".svh": "systemverilog",
    ".v": "verilog",
    ".py": "python",
    ".pio": "pioasm",
    ".rdl": "systemrdl",
    ".xdc": "tcl",
    ".tcl": "tcl",
    ".json": "json",
    ".md": "markdown",
}


def main() -> int:
    ap = argparse.ArgumentParser(description="Assemble a self-contained LLM offload bundle.")
    ap.add_argument("-o", "--output", required=True, help="Output markdown path (e.g. build/offload/task.md)")
    ap.add_argument("--prompt-file", required=True, help="Markdown file with task instructions")
    ap.add_argument("--files", nargs="*", default=[], help="Repo-relative reference files to embed")
    args = ap.parse_args()

    out_path = ROOT / args.output
    out_path.parent.mkdir(parents=True, exist_ok=True)

    parts: list[str] = []
    parts.append((ROOT / args.prompt_file).read_text(encoding="utf-8").strip())

    if args.files:
        parts.append("\n---\n\n## Reference Project Files (Read-Only Context)\n")
        for rel in args.files:
            fpath = ROOT / rel
            lang = EXT_LANG.get(fpath.suffix, "")
            content = fpath.read_text(encoding="utf-8").rstrip()
            parts.append(f"### `{rel}`\n\n```{lang}\n{content}\n```\n")

    out_path.write_text("\n\n".join(parts) + "\n", encoding="utf-8")
    print(f"[offload] wrote {out_path.relative_to(ROOT)} ({out_path.stat().st_size} bytes)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
