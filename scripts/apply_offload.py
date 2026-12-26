#!/usr/bin/env python3
"""Extract `### FILE: <relative_path>` fenced code blocks from an LLM response into the repo.

Usage:
    python3 scripts/apply_offload.py build/offload/response.md
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

# Matches:
# ### FILE: path/to/file.ext
# ```optional_lang
# ...content...
# ```
FILE_BLOCK_RE = re.compile(
    r"^###\s+FILE:\s*([^\s`]+)\s*\n```[^\n]*\n(.*?)\n```",
    re.MULTILINE | re.DOTALL,
)


def main() -> int:
    ap = argparse.ArgumentParser(description="Apply fenced FILE blocks from an offload response.")
    ap.add_argument("response_md", help="Path to the external LLM response markdown file")
    ap.add_argument("--dry-run", action="store_true", help="List files without writing")
    args = ap.parse_args()

    text = Path(args.response_md).read_text(encoding="utf-8")
    matches = FILE_BLOCK_RE.findall(text)
    if not matches:
        print("Error: no `### FILE: <path>` fenced blocks found.", file=sys.stderr)
        return 1

    for rel_path, content in matches:
        dest = (ROOT / rel_path).resolve()
        if not str(dest).startswith(str(ROOT)):
            print(f"Error: refusing to write outside repo: {rel_path}", file=sys.stderr)
            return 1
        if args.dry_run:
            print(f"[dry-run] would write {rel_path} ({len(content.splitlines())} lines)")
            continue
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_text(content + "\n", encoding="utf-8")
        print(f"[apply] wrote {rel_path} ({len(content.splitlines())} lines)")

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
