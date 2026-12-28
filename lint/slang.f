# Strict IEEE 1800 SystemVerilog static analysis flags for slang
# Top module and bus filelist are passed by Makefile (`--top pio_$(BUS)_top -f lint/bus_$(BUS).f`).
--lint-only
-Weverything
-Wno-unused-but-set-variable
-Wno-sign-conversion
