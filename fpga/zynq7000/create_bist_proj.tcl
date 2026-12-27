# ==============================================================================
# Vivado TCL script: Autonomous On-Chip Hardware BIST for ahb5_pio (Zynq-7000)
# Default part: xc7z010clg400-1 (Zynq-7010)
# Usage:
#   vivado -mode batch -source fpga/zynq7000/create_bist_proj.tcl
#   vivado -mode batch -source fpga/zynq7000/create_bist_proj.tcl -tclargs xc7z020clg400-1
# ==============================================================================

set part_name "xc7z010clg400-1"
if {[llength $argv] > 0} {
  set part_name [lindex $argv 0]
}

set script_dir [file dirname [file normalize [info script]]]
set repo_root  [file normalize "$script_dir/../.."]
set proj_name  "ahb5_pio_zynq_bist"
set proj_dir   "$repo_root/build/vivado/$proj_name"

file mkdir $proj_dir
create_project $proj_name $proj_dir -part $part_name -force

# 1. Load RTL from single-source-of-truth lint/sv_filelist.f
set fp [open "$repo_root/lint/sv_filelist.f" r]
set file_data [read $fp]
close $fp

set rtl_files [list]
foreach line [split $file_data "\n"] {
  set line [string trim $line]
  if {$line eq "" || [string match "#*" $line]} { continue }
  lappend rtl_files "$repo_root/$line"
}
lappend rtl_files "$script_dir/ahb5_pio_zynq_bist.sv"

add_files -fileset sources_1 $rtl_files
set_property top ahb5_pio_zynq_bist [current_fileset]
set_property verilog_define [list TARGET_FPGA=1] [get_filesets sources_1]

# 2. Add constraints & portable simulation testbenches
add_files -fileset constrs_1 "$script_dir/ahb5_pio_zynq_bist.xdc"
add_files -fileset sim_1 [list \
  "$script_dir/tb_ahb5_pio_zynq_bist.sv" \
  "$repo_root/tb/sv/tb_ahb5_pio_portable.sv" \
]
set_property top tb_ahb5_pio_zynq_bist [get_filesets sim_1]
update_compile_order -fileset sources_1
update_compile_order -fileset sim_1

puts "=== Project $proj_name created for $part_name in $proj_dir ==="
