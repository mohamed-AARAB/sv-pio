# Vivado TCL script for creating ahb5_pio Zynq-7000 project
set part_name "xc7z020clg400-1"
if { [llength $argv] > 0 } {
    set part_name [lindex $argv 0]
}

set proj_dir "build/vivado/ahb5_pio_zynq"
file mkdir $proj_dir

create_project ahb5_pio_zynq $proj_dir -part $part_name -force

# Parse lint/sv_filelist.f
set filelist_path "lint/sv_filelist.f"
set fp [open $filelist_path r]
set file_data [read $fp]
close $fp

set sv_files [list]
foreach line [split $file_data "\n"] {
    set line [string trim $line]
    if {$line eq "" || [string match "#*" $line]} {
        continue
    }
    lappend sv_files $line
}

# Add wrapper
lappend sv_files "fpga/zynq7000/ahb5_pio_zynq_wrapper.sv"

add_files -fileset sources_1 $sv_files
set_property verilog_define [list TARGET_FPGA=1] [get_filesets sources_1]

# Add constraints
add_files -fileset constrs_1 "fpga/zynq7000/ahb5_pio_zynq_generic.xdc"

# Create Block Design
create_bd_design "pio_bd"
current_bd_design "pio_bd"

# 1. Clock Wizard
set clk_wiz [create_bd_cell -type ip -vlnv xilinx.com:ip:clk_wiz:6.0 clk_wiz]
set_property -dict [list CONFIG.CLK_IN1_BOARD_INTERFACE {sys_clock} CONFIG.USE_BOARD_FLOW {true}] $clk_wiz

# 2. JTAG to AXI Master
set jtag_axi [create_bd_cell -type ip -vlnv xilinx.com:ip:jtag_axi:1.2 jtag_axi]
set_property -dict [list CONFIG.PROTOCOL {2}] $jtag_axi

# 3. AXI AHB-Lite Bridge
set axi_ahblite_bridge [create_bd_cell -type ip -vlnv xilinx.com:ip:axi_ahblite_bridge:3.0 axi_ahblite_bridge]
set_property -dict [list CONFIG.C_AHB_PROTOCOL {2} CONFIG.C_Family {zynq}] $axi_ahblite_bridge

# 4. RTL Module Reference for ahb5_pio_zynq_wrapper
set pio_wrapper [create_bd_cell -type module -module_name ahb5_pio_zynq_wrapper]

# ==============================================================================
# Note on Zynq Processing System (PS) Alternative (Commented Out):
# To replace jtag_axi with the ARM Cortex-A9 Processing System (PS):
# 
# set ps7 [create_bd_cell -type ip -vlnv xilinx.com:ip:processing_system7:5.5 processing_system7_0]
# apply_bd_automation -rule xilinx.com:bd_rule:processing_system7 -config {make_external_fixio {N/A} apply_board_preset {t} } $ps7
# 
# # Connect processing_system7_0/M_AXI_GP0 to axi_ahblite_bridge/S_AXI
# # connect_bd_intf_net [get_bd_intf_pins processing_system7_0/M_AXI_GP0] [get_bd_intf_pins axi_ahblite_bridge/S_AXI]
# ==============================================================================

save_bd_design
validate_bd_design
