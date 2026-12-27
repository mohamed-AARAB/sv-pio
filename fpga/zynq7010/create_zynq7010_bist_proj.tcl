# ==============================================================================
# Vivado Project Creation Script for AHB5 PIO Zynq-7010 Hardware BIST
# ==============================================================================

set proj_name "ahb5_pio_zynq7010_bist"
set proj_dir  "./vivado_proj"
set part_num  "xc7z010clg400-1"

if {[llength [info script]] > 0 && [lindex $argv 0] ne ""} {
  set part_num [lindex $argv 0]
}

puts "=== Creating Vivado Project: $proj_name for part $part_num ==="

create_project -force $proj_name $proj_dir -part $part_num

# Add RTL from filelist
set filelist_path "../../lint/sv_filelist.f"
set fp [open $filelist_path r]
set file_data [read $fp]
close $fp

set rtl_files {}
foreach line [split $file_data "\n"] {
  set line [string trim $line]
  if {$line eq "" || [string match "#*" $line]} {continue}
  lappend rtl_files "../../$line"
}

# Add Hardware BIST top level
lappend rtl_files "ahb5_pio_hw_bist.sv"

add_files -fileset sources_1 $rtl_files
set_property top ahb5_pio_hw_bist [current_fileset]

# Add Constraints
add_files -fileset constrs_1 "zynq7010_bist.xdc"

# Add Simulation Testbench
add_files -fileset sim_1 "tb_zynq7010_bist.sv"
set_property top tb_zynq7010_bist [get_filesets sim_1]

# Set Verilog defines for FPGA synthesis
set_property verilog_define {TARGET_FPGA=1} [current_fileset]

puts "=== Project $proj_name successfully created! ==="
