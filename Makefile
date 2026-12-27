# Makefile for ahb5_pio (moha:moha:ahb5_pio:0.1.0)
# Run natively (`make lint`) or inside the minimal Docker container (`make ENV=docker lint`).

SHELL        := /usr/bin/env bash
ENV          ?= local
SIM          ?= verilator
WAVES        ?= 0
DOCKER_IMAGE ?= ahb5_pio-eda:dev

SV_FILES := $(shell grep -v '^\s*#' verible.filelist | grep -v '^\s*$$')

ifeq ($(ENV),docker)
  RUN := ./docker/run-in-docker.sh
else
  RUN :=
endif

.PHONY: help all fmt fmt-check lint lint-verilator lint-slang lint-verible \
        csr pioasm pio-progs sim sim-waves sim-sv formal synth docs clean \
        docker-build docker-build-ci docker-shell

help:
	@echo "ahb5_pio — Industry-ready FPGA + ASIC IP Makefile"
	@echo ""
	@echo "Usage: make [ENV=local|docker] <target>"
	@echo ""
	@echo "Targets:"
	@echo "  fmt             Format SystemVerilog RTL in-place (Verible)"
	@echo "  fmt-check       Verify SystemVerilog formatting (CI check)"
	@echo "  lint            Run full static lint suite (Verilator + slang + Verible)"
	@echo "  csr             Generate PeakRDL SV, C header, Markdown/HTML docs from csr/ahb5_pio.rdl"
	@echo "  pioasm          Build host pioasm 2.3.1 from /usr/share/pico-sdk/tools/pioasm"
	@echo "  pio-progs       Assemble tb/programs/*.pio -> build/programs/*.json via pioasm"
	@echo "  sim             Run cocotb + Verilator verification suite (WAVES=1 for FST)"
	@echo "  sim-waves       Run cocotb simulation with FST waveform capture"
	@echo "  sim-sv          Run portable SV testbenches (tb_ahb5_pio_portable + tb_ahb5_pio_zynq_bist)"
	@echo "  formal          Run SymbiYosys formal verification (bmc + prove + cover)"
	@echo "  synth           Run Yosys + yosys-slang synthesis & area/loop check"
	@echo "  docs            Build Doxygen + Symbolator + WaveDrom + Sphinx HTML datasheet"
	@echo "  docker-build    Build minimal dev Docker image ($(DOCKER_IMAGE))"
	@echo "  docker-build-ci Build ultra-slim CI lint/formal/synth image"
	@echo "  docker-shell    Open interactive shell inside the Docker dev container"
	@echo "  all             Run fmt-check, lint, sim, formal, synth, docs"
	@echo "  clean           Remove build/ artifacts"

all: fmt-check lint sim formal synth docs
# ------------------------------------------------------------------------------
# Formatting & Static Linting
# ------------------------------------------------------------------------------
fmt:
	$(RUN) verible-verilog-format --inplace --flagfile=lint/verible_format.flags $(SV_FILES)

fmt-check:
	$(RUN) bash -c 'set -e; for f in $(SV_FILES); do verible-verilog-format --verify --flagfile=lint/verible_format.flags "$$f"; done'

lint: lint-verilator lint-slang lint-verible

lint-verilator:
	$(RUN) verilator --lint-only -Wall --timing --top-module ahb5_pio_top lint/verilator.vlt -f lint/sv_filelist.f

lint-slang:
	$(RUN) slang -f lint/slang.f

lint-verible:
	$(RUN) verible-verilog-lint --rules_config=lint/verible.rules $(SV_FILES)

# ------------------------------------------------------------------------------
# CSR Generation (PeakRDL)
# ------------------------------------------------------------------------------
csr:
	$(RUN) python3 csr/scripts/gen_csr.py

# ------------------------------------------------------------------------------
# PIO Assembler (host pico-sdk pioasm -> JSON for cocotb example tests)
# ------------------------------------------------------------------------------
PICO_SDK_PIOASM ?= /usr/share/pico-sdk/tools/pioasm
PIOASM_BIN      := build/tools/pioasm

pioasm: $(PIOASM_BIN)

$(PIOASM_BIN):
	mkdir -p build/tools/pioasm_build
	cmake -S $(PICO_SDK_PIOASM) -B build/tools/pioasm_build -G Ninja \
	  -DCMAKE_BUILD_TYPE=Release -DPIOASM_VERSION_STRING=2.3.1
	cmake --build build/tools/pioasm_build -j "$$(nproc)"
	cp build/tools/pioasm_build/pioasm $(PIOASM_BIN)

pio-progs: $(PIOASM_BIN)
	mkdir -p build/programs
	@for f in tb/programs/*.pio; do \
	  [ -e "$$f" ] || continue; \
	  out="build/programs/$$(basename "$$f" .pio).json"; \
	  echo "[pioasm] $$f -> $$out"; \
	  $(PIOASM_BIN) -o json "$$f" "$$out"; \
	done

# ------------------------------------------------------------------------------
# Simulation (cocotb + Verilator)
# ------------------------------------------------------------------------------
sim:
	$(RUN) env SIM=$(SIM) WAVES=$(WAVES) pytest -v tb/cocotb/test_runner.py

sim-waves:
	$(MAKE) ENV=$(ENV) SIM=$(SIM) WAVES=1 sim

sim-sv:
	$(RUN) bash -c 'set -e; \
	  verilator --binary --timing -Wall --assert -j 4 -Mdir build/sv_sim_portable --top-module tb_ahb5_pio_portable lint/verilator.vlt -f lint/sv_filelist.f tb/sv/tb_ahb5_pio_portable.sv; \
	  ./build/sv_sim_portable/Vtb_ahb5_pio_portable; \
	  verilator --binary --timing -Wall --assert -j 4 -Mdir build/sv_sim_bist --top-module tb_ahb5_pio_zynq_bist lint/verilator.vlt -f lint/sv_filelist.f fpga/zynq7000/ahb5_pio_zynq_bist.sv fpga/zynq7000/tb_ahb5_pio_zynq_bist.sv; \
	  ./build/sv_sim_bist/Vtb_ahb5_pio_zynq_bist'

# ------------------------------------------------------------------------------
# Formal Verification (SymbiYosys + yosys-slang + Z3)
# ------------------------------------------------------------------------------
formal:
	mkdir -p build/formal
	$(RUN) sby -f --prefix build/formal/ahb5_pio_ahb5 tb/formal/ahb5_pio_ahb5.sby

# ------------------------------------------------------------------------------
# Synthesis (Yosys + yosys-slang)
# ------------------------------------------------------------------------------
synth:
	mkdir -p build/synth
	$(RUN) yosys -c synth/yosys_synth.tcl

# ------------------------------------------------------------------------------
# Documentation (Doxygen + Breathe + Symbolator + WaveDrom + Sphinx)
# ------------------------------------------------------------------------------
docs:
	mkdir -p build/docs/doxygen build/docs/html
	$(RUN) python3 docs/scripts/gen_diagrams.py
	$(RUN) doxygen docs/Doxyfile
	$(RUN) sphinx-build -b html docs/source build/docs/html

# ------------------------------------------------------------------------------
# Minimal Multi-Stage Docker Dev Environment
# ------------------------------------------------------------------------------
docker-build:
	DOCKER_BUILDKIT=1 docker build --target dev -t $(DOCKER_IMAGE) -f docker/Dockerfile .

docker-build-ci:
	DOCKER_BUILDKIT=1 docker build --target ci-lint -t ahb5_pio-eda:ci-lint -f docker/Dockerfile .

docker-shell:
	./docker/run-in-docker.sh bash

clean:
	rm -rf build/ results.xml sim_build/ .pytest_cache/
