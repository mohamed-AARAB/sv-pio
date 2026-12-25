# syntax=docker/dockerfile:1.7
# Minimal, multi-stage SystemVerilog FPGA + ASIC EDA container for ahb5_pio
#
# Targets:
#   - ci-lint : Ultra-minimal lint + formal + synth image (Verilator, slang, Verible, Yosys+slang, sby, z3)
#   - dev     : Full dev image (+ cocotb, pytest, PeakRDL, Sphinx+Breathe+Doxygen+WaveDrom+Symbolator, FuseSoC)
#
# Build:
#   docker build --target dev     -t ahb5_pio-eda:dev     -f docker/Dockerfile .
#   docker build --target ci-lint -t ahb5_pio-eda:ci-lint -f docker/Dockerfile .

ARG DEBIAN_VER=trixie-slim
ARG VERIBLE_VER=v0.0-4318-g18044dc8
ARG SLANG_VER=v7.0
ARG OSS_CAD_DATE=20261225
ARG OSS_CAD_TAG=2026-12-25

# ==============================================================================
# Stage 1: Fetch prebuilt Verible (format + lint + LSP), keep ONLY 3 binaries
# ==============================================================================
FROM debian:${DEBIAN_VER} AS verible-stage
ARG VERIBLE_VER
ARG TARGETARCH
RUN apt-get update && apt-get install -y --no-install-recommends curl ca-certificates tar binutils && \
    rm -rf /var/lib/apt/lists/*
RUN ARCH_TAG=$([ "$TARGETARCH" = "arm64" ] && echo "arm64" || echo "x86_64") && \
    mkdir -p /opt/verible/bin /tmp/verible && \
    curl -fsSL "https://github.com/chipsalliance/verible/releases/download/${VERIBLE_VER}/verible-${VERIBLE_VER}-linux-static-${ARCH_TAG}.tar.gz" \
      | tar -xz --strip-components=1 -C /tmp/verible && \
    for b in verible-verilog-lint verible-verilog-format verible-verilog-ls; do \
      cp "/tmp/verible/bin/${b}" /opt/verible/bin/ && \
      strip --strip-unneeded "/opt/verible/bin/${b}" || true; \
    done && \
    rm -rf /tmp/verible

# ==============================================================================
# Stage 2: Build slang CLI (IEEE 1800 SV static linter), stripped
# ==============================================================================
FROM debian:${DEBIAN_VER} AS slang-stage
ARG SLANG_VER
RUN apt-get update && apt-get install -y --no-install-recommends \
      build-essential cmake ninja-build git python3 ca-certificates binutils && \
    rm -rf /var/lib/apt/lists/*
RUN git clone --depth 1 --branch "${SLANG_VER}" https://github.com/MikePopoloski/slang.git /src/slang && \
    cmake -S /src/slang -B /src/slang/build -G Ninja \
      -DCMAKE_BUILD_TYPE=MinSizeRel \
      -DCMAKE_INSTALL_PREFIX=/opt/slang \
      -DSLANG_INCLUDE_TESTS=OFF \
      -DSLANG_INCLUDE_DOCS=OFF \
      -DSLANG_INCLUDE_TOOLS=ON && \
    cmake --build /src/slang/build --target slang -j "$(nproc)" && \
    mkdir -p /opt/slang/bin && \
    cp /src/slang/build/bin/slang /opt/slang/bin/slang && \
    strip --strip-unneeded /opt/slang/bin/slang && \
    rm -rf /src/slang

# ==============================================================================
# Stage 3: Surgically extract ONLY Yosys (+ read_slang + ABC) & SymbiYosys
#          from pinned oss-cad-suite (~20s build, ~95% bloat discarded)
# ==============================================================================
FROM debian:${DEBIAN_VER} AS yosys-stage
ARG OSS_CAD_DATE
ARG OSS_CAD_TAG
ARG TARGETARCH
RUN apt-get update && apt-get install -y --no-install-recommends \
      curl ca-certificates tar python3 binutils && \
    rm -rf /var/lib/apt/lists/*
RUN <<'EOF'
set -eu
ARCH_TAG=$([ "$TARGETARCH" = "arm64" ] && echo "arm64" || echo "x64")
mkdir -p /tmp/ocs /opt/yosys/bin /opt/yosys/libexec /opt/yosys/lib /opt/yosys/share
curl -fsSL "https://github.com/YosysHQ/oss-cad-suite-build/releases/download/${OSS_CAD_TAG}/oss-cad-suite-linux-${ARCH_TAG}-${OSS_CAD_DATE}.tgz" \
  | tar -xz -C /tmp/ocs

python3 - <<'PY'
import os, re, shutil, subprocess
from pathlib import Path

src = Path("/tmp/ocs/oss-cad-suite")
dst = Path("/opt/yosys")

# 1. Copy Yosys + ABC + SymbiYosys entrypoints & libexec binaries
for name in ("yosys", "yosys-abc", "yosys-smtbmc", "yosys-filterlib", "yosys-witness", "sby"):
    for sub in ("bin", "libexec"):
        p = src / sub / name
        if p.exists() or p.is_symlink():
            out = dst / sub / name
            out.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(p, out, follow_symlinks=True)

# 2. Copy Yosys & SBY share directories (simcells, techmap, slang plugin if any, smtbmc/sby python)
for sub in ("share/yosys", "share/sby"):
    sp = src / sub
    if sp.exists():
        shutil.copytree(sp, dst / sub, dirs_exist_ok=True)

# Also copy smtbmc/sby python packages from oss-cad-suite's lib/python*/site-packages if present
for py_pkg in ("sby", "smtio", "click"):
    for match in (src / "lib").glob(f"python*/site-packages/{py_pkg}*"):
        target = dst / "share/yosys/python3" / match.name
        if match.is_dir():
            shutil.copytree(match, target, dirs_exist_ok=True)
        else:
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(match, target)

# 3. Recursively collect ONLY shared libs needed by copied ELF binaries/plugins
def elf_needed(path: Path) -> list[str]:
    res = subprocess.run(["readelf", "-d", str(path)], capture_output=True, text=True)
    if res.returncode != 0:
        return []
    return re.findall(r"\(NEEDED\)\s+Shared library:\s+\[([^\]]+)\]", res.stdout)

src_lib = src / "lib"
dst_lib = dst / "lib"
queue = []
for root_dir in (dst / "bin", dst / "libexec", dst / "share/yosys/plugins"):
    if root_dir.exists():
        for f in root_dir.rglob("*"):
            if f.is_file():
                queue.append(f)

# Always include dynamic loader from oss-cad-suite/lib (used by wrapper scripts)
for ld in src_lib.glob("ld-linux*.so*"):
    out_ld = dst_lib / ld.name
    shutil.copy2(ld, out_ld, follow_symlinks=True)
    queue.append(out_ld)

seen = set()
while queue:
    cur = queue.pop()
    for libname in elf_needed(cur):
        if libname in seen:
            continue
        seen.add(libname)
        cand = src_lib / libname
        if cand.exists():
            out_so = dst_lib / libname
            shutil.copy2(cand, out_so, follow_symlinks=True)
            queue.append(out_so)

# 4. Rewrite pure-Python tool scripts (sby, yosys-smtbmc, yosys-witness) to use system python3
#    with PYTHONPATH pointing at /opt/yosys/share/yosys/python3 (no bundled python bloat!)
for py_tool in ("sby", "yosys-smtbmc", "yosys-witness"):
    p = dst / "bin" / py_tool
    if not p.exists():
        continue
    raw = p.read_bytes()
    if raw.startswith(b"#!"):
        text = raw.decode("utf-8", errors="ignore")
        lines = text.splitlines()
        if "python" in lines[0] or "tabbypy" in lines[0] or "exec" in text:
            lex = src / "libexec" / py_tool
            if lex.exists() and lex.read_bytes().startswith(b"#!"):
                text = lex.read_text(encoding="utf-8", errors="ignore")
                lines = text.splitlines()
            if lines and lines[0].startswith("#!"):
                lines[0] = "#!/usr/bin/env python3"
                lines.insert(1, "import sys; sys.path.insert(0, '/opt/yosys/share/yosys/python3')")
                p.write_text("\n".join(lines) + "\n", encoding="utf-8")
                p.chmod(0o755)
                if (dst / "libexec" / py_tool).exists():
                    (dst / "libexec" / py_tool).unlink()
PY

find /opt/yosys/libexec /opt/yosys/lib /opt/yosys/share/yosys/plugins -type f \
  -exec strip --strip-unneeded {} + 2>/dev/null || true
/opt/yosys/bin/yosys -V
/opt/yosys/bin/yosys -q -p "help read_slang"
rm -rf /tmp/ocs
EOF

# ==============================================================================
# Stage 4: Ultra-slim Python venv via uv (cocotb, PeakRDL, Sphinx/Breathe/WaveDrom)
# ==============================================================================
FROM debian:${DEBIAN_VER} AS python-stage
COPY --from=ghcr.io/astral-sh/uv:latest /uv /usr/local/bin/uv
RUN apt-get update && apt-get install -y --no-install-recommends \
      python3 python3-dev gcc ca-certificates && \
    rm -rf /var/lib/apt/lists/*
RUN <<'EOF'
set -eu
uv venv --python /usr/bin/python3 /opt/venv
VIRTUAL_ENV=/opt/venv uv pip install --no-cache \
  cocotb pytest fusesoc \
  peakrdl peakrdl-regblock peakrdl-cheader peakrdl-markdown peakrdl-html \
  sphinx breathe sphinxcontrib-wavedrom wavedrom myst-parser furo \
  click
/opt/venv/bin/pytest --version
/opt/venv/bin/peakrdl --version
/opt/venv/bin/sphinx-build --version
find /opt/venv -type d -name "__pycache__" -exec rm -rf {} + 2>/dev/null || true
find /opt/venv -type d -name "tests" -exec rm -rf {} + 2>/dev/null || true
EOF

# ==============================================================================
# Target A: ci-lint (Ultra-minimal lint + formal + synth runtime)
# ==============================================================================
FROM debian:${DEBIAN_VER} AS ci-lint

RUN apt-get update && apt-get install -y --no-install-recommends \
      make python3 verilator z3 libreadline8t64 libtcl8.6 libtommath1 libffi8 zlib1g ca-certificates && \
    rm -rf /var/lib/apt/lists/* /usr/share/doc/* /usr/share/man/*

COPY --from=verible-stage /opt/verible /opt/verible
COPY --from=slang-stage   /opt/slang   /opt/slang
COPY --from=yosys-stage   /opt/yosys   /opt/yosys

ENV PATH="/opt/verible/bin:/opt/slang/bin:/opt/yosys/bin:${PATH}" \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1

WORKDIR /work
CMD ["bash"]

# ==============================================================================
# Target B: dev (Full FPGA+ASIC dev: sim + formal + lint + synth + CSR + docs)
# ==============================================================================
FROM ci-lint AS dev

RUN apt-get update && apt-get install -y --no-install-recommends \
      g++ ccache perl libpython3.13 \
      doxygen libcairo2 libxcb1-dev \
      && rm -rf /var/lib/apt/lists/* /usr/share/doc/* /usr/share/man/*

COPY --from=python-stage /opt/venv /opt/venv

ENV PATH="/opt/venv/bin:${PATH}" \
    CCACHE_DIR="/ccache"

WORKDIR /work
CMD ["bash"]
