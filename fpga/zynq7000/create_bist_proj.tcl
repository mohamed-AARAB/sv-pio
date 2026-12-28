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
set proj_name  "pio_zynq_bist"
set proj_dir   "$repo_root/build/vivado/$proj_name"

file mkdir $proj_dir
create_project $proj_name $proj_dir -part $part_name -force

# 1. Load RTL from single-source-of-truth lint/bus_ahb5.f (supports nested -f)
proc read_sv_filelist {root fpath} {
  set res [list]
  set fp [open "$root/$fpath" r]
  set data [read $fp]
  close $fp
  foreach line [split $data "\n"] {
    set line [string trim $line]
    if {$line eq "" || [string match "#*" $line]} { continue }
    if {[string match "-f *" $line]} {
      set sub [string trim [string range $line 3 end]]
      set res [concat $res [read_sv_filelist $root $sub]]
    } else {
      lappend res "$root/$line"
    }
  }
  return $res
}

set rtl_files [read_sv_filelist $repo_root "lint/bus_ahb5.f"]
lappend rtl_files "$script_dir/pio_zynq_bist.sv"

add_files -fileset sources_1 $rtl_files
set_property top pio_zynq_bist [current_fileset]
set_property verilog_define [list TARGET_FPGA=1] [get_filesets sources_1]

# 2. Add constraints & portable simulation testbenches
add_files -fileset constrs_1 "$script_dir/pio_zynq_bist.xdc"
add_files -fileset sim_1 [list \
  "$script_dir/tb_pio_zynq_bist.sv" \
  "$repo_root/tb/sv/tb_pio_ahb5_portable.sv" \
]
set_property top tb_pio_zynq_bist [get_filesets sim_1]
update_compile_order -fileset sources_1
update_compile_order -fileset sim_1

puts "=== Project $proj_name created for $part_name in $proj_dir ==="
