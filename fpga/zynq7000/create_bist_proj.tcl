# ==============================================================================
# Vivado TCL script: Autonomous On-Chip Hardware BIST for moha:periph:pio (Zynq-7000)
# Supports both AXI4-Lite (default) and AHB5!
# Usage:
#   vivado -mode batch -source fpga/zynq7000/create_bist_proj.tcl
#   vivado -mode batch -source fpga/zynq7000/create_bist_proj.tcl -tclargs ahb5
#   vivado -mode batch -source fpga/zynq7000/create_bist_proj.tcl -tclargs axil xc7z020clg400-1
# ==============================================================================

set bus_type  "axil"
set part_name "xc7z010clg400-1"
if {[llength $argv] > 0} {
  set bus_type [string tolower [lindex $argv 0]]
}
if {[llength $argv] > 1} {
  set part_name [lindex $argv 1]
}
if {$bus_type ne "ahb5" && $bus_type ne "axil"} {
  error "Unsupported bus_type '$bus_type'. Expected 'ahb5' or 'axil'."
}

set script_dir [file dirname [file normalize [info script]]]
set repo_root  [file normalize "$script_dir/../.."]
set proj_name  "pio_zynq_${bus_type}_bist"
set proj_dir   "$repo_root/build/vivado/$proj_name"

file mkdir $proj_dir
create_project $proj_name $proj_dir -part $part_name -force

# 1. Load RTL from single-source-of-truth lint/bus_<bus>.f (supports nested -f)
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

set rtl_files [read_sv_filelist $repo_root "lint/bus_${bus_type}.f"]
lappend rtl_files "$script_dir/pio_zynq_${bus_type}_bist.sv"

add_files -fileset sources_1 $rtl_files
set_property top "pio_zynq_${bus_type}_bist" [current_fileset]
set_property verilog_define [list TARGET_FPGA=1] [get_filesets sources_1]

# 2. Add constraints & portable simulation testbenches
add_files -fileset constrs_1 "$script_dir/pio_zynq_bist.xdc"
add_files -fileset sim_1 [list \
  "$script_dir/tb_pio_zynq_${bus_type}_bist.sv" \
  "$repo_root/tb/sv/tb_pio_${bus_type}_portable.sv" \
]
set_property top "tb_pio_zynq_${bus_type}_bist" [get_filesets sim_1]
update_compile_order -fileset sources_1
update_compile_order -fileset sim_1

puts "=== Project $proj_name (BUS=$bus_type) created for $part_name in $proj_dir ==="
