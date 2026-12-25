# Strict IEEE 1800 SystemVerilog static analysis flags for slang
--lint-only
--top ahb5_pio_top
-Weverything
-Wno-unused-but-set-variable
-Wno-sign-conversion
-f lint/sv_filelist.f
