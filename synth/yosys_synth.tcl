# Yosys + slang (built-in sv-elab or plugin) synthesis sanity & area report for moha:periph:pio
# Run via: BUS=ahb5 yosys -c synth/yosys_synth.tcl

yosys -import

# Load slang plugin only on older Yosys (<0.67) where read_slang is external
if {[catch {help read_slang}]} {
    plugin -i slang
}

set bus [expr {[info exists ::env(BUS)] ? $::env(BUS) : "ahb5"}]
set top_module "pio_${bus}_top"
set filelist "lint/bus_${bus}.f"
set out_dir "build/synth"
file mkdir $out_dir

read_slang -DSYNTHESIS -f $filelist --top $top_module

# Generic technology-independent synthesis
yosys hierarchy -check -top $top_module
yosys proc
yosys opt_expr
yosys opt_clean
yosys check -assert
yosys fsm
yosys opt
yosys memory
yosys opt
yosys techmap
yosys opt -full

# Fail hard on combinational loops or unresolved issues
yosys check -assert

# Report gate/cell statistics
yosys stat
yosys tee -o $out_dir/${top_module}_stat.txt stat

# Export synthesized JSON + structural Verilog netlist
yosys write_json $out_dir/${top_module}_generic.json
yosys write_verilog -noattr $out_dir/${top_module}_generic.v
