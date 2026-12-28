# ==============================================================================
# Vivado TCL script: JTAG-to-AXI Hardware Testbench for moha:periph:pio (Zynq-7000)
# Supports both native AXI4-Lite (default, no bridge!) and AHB5 (via axi_ahblite_bridge).
# Usage:
#   vivado -mode batch -source fpga/zynq7000/create_jtag_proj.tcl
#   vivado -mode batch -source fpga/zynq7000/create_jtag_proj.tcl -tclargs ahb5
#   vivado -mode batch -source fpga/zynq7000/create_jtag_proj.tcl -tclargs axil xc7z020clg400-1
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
set proj_name  "pio_zynq_${bus_type}_jtag"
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
lappend rtl_files "$script_dir/pio_zynq_${bus_type}_wrapper.sv"
lappend rtl_files "$script_dir/pio_zynq_${bus_type}_bd_wrap.v"

add_files -fileset sources_1 $rtl_files
set_property verilog_define [list TARGET_FPGA=1] [get_filesets sources_1]
add_files -fileset constrs_1 "$script_dir/pio_zynq_jtag.xdc"
update_compile_order -fileset sources_1

# 2. Build Block Design
create_bd_design "pio_${bus_type}_jtag_bd"

# External ports (clock, active-low reset, 16 bidirectional PIO GPIOs, 2 IRQs)
set p_clk  [create_bd_port -dir I -type clk -freq_hz 100000000 clk_i]
set p_rstn [create_bd_port -dir I -type rst rst_ni]
set_property CONFIG.POLARITY ACTIVE_LOW $p_rstn
set p_gpio [create_bd_port -dir IO -from 15 -to 0 pio_gpio_io]
set p_irq  [create_bd_port -dir O -from 1 -to 0 irq_o]

# Clock Wizard (MMCM, 100 MHz in -> 100 MHz clean BUFG out + locked)
set clk_wiz [create_bd_cell -type ip -vlnv xilinx.com:ip:clk_wiz:6.0 clk_wiz_0]
set_property -dict [list \
  CONFIG.PRIM_IN_FREQ {100.000} \
  CONFIG.CLKOUT1_REQUESTED_OUT_FREQ {100.000} \
  CONFIG.RESET_TYPE {ACTIVE_LOW} \
  CONFIG.USE_LOCKED {true} \
] $clk_wiz

# Processor System Reset (synchronized active-low peripheral_aresetn)
set rst_sys [create_bd_cell -type ip -vlnv xilinx.com:ip:proc_sys_reset:5.0 proc_sys_reset_0]

# JTAG-to-AXI Master
set jtag_axi [create_bd_cell -type ip -vlnv xilinx.com:ip:jtag_axi:1.2 jtag_axi_0]

# RTL Module Reference (Verilog-2001 stub wrapping pio_zynq_<bus>_wrapper.sv)
set pio [create_bd_cell -type module -reference "pio_zynq_${bus_type}_bd_wrap" pio_0]

# 3. Wire clocks & resets
connect_bd_net $p_clk  [get_bd_pins clk_wiz_0/clk_in1]
connect_bd_net $p_rstn [get_bd_pins clk_wiz_0/resetn] [get_bd_pins proc_sys_reset_0/ext_reset_in]
connect_bd_net [get_bd_pins clk_wiz_0/locked] [get_bd_pins proc_sys_reset_0/dcm_locked]

if {$bus_type eq "axil"} {
  # Native AXI4-Lite path: JTAG-to-AXI (PROTOCOL=2: AXI4LITE) -> pio_axil_top directly!
  set_property -dict [list CONFIG.PROTOCOL {2} CONFIG.M_AXI_DATA_WIDTH {32}] $jtag_axi

  connect_bd_net [get_bd_pins clk_wiz_0/clk_out1] \
    [get_bd_pins proc_sys_reset_0/slowest_sync_clk] \
    [get_bd_pins jtag_axi_0/aclk] \
    [get_bd_pins pio_0/clk_i]
  connect_bd_net [get_bd_pins proc_sys_reset_0/peripheral_aresetn] \
    [get_bd_pins jtag_axi_0/aresetn] \
    [get_bd_pins pio_0/rst_ni]

  connect_bd_intf_net [get_bd_intf_pins jtag_axi_0/M_AXI] [get_bd_intf_pins pio_0/s_axi]

  assign_bd_address -offset 0x40000000 -range 16K -target_address_space [get_bd_addr_spaces jtag_axi_0/Data] \
    [get_bd_addr_segs pio_0/s_axi/reg0]
} else {
  # AHB5 path: JTAG-to-AXI (PROTOCOL=0: AXI4) -> axi_ahblite_bridge -> pio_ahb5_top
  set_property -dict [list CONFIG.PROTOCOL {0} CONFIG.M_AXI_DATA_WIDTH {32}] $jtag_axi

  set ahb_br [create_bd_cell -type ip -vlnv xilinx.com:ip:axi_ahblite_bridge:3.0 axi_ahblite_bridge_0]
  set_property -dict [list CONFIG.C_M_AHB_DWIDTH {32} CONFIG.C_S_AXI_DATA_WIDTH {32}] $ahb_br

  connect_bd_net [get_bd_pins clk_wiz_0/clk_out1] \
    [get_bd_pins proc_sys_reset_0/slowest_sync_clk] \
    [get_bd_pins jtag_axi_0/aclk] \
    [get_bd_pins axi_ahblite_bridge_0/s_axi_aclk] \
    [get_bd_pins pio_0/clk_i]
  connect_bd_net [get_bd_pins proc_sys_reset_0/peripheral_aresetn] \
    [get_bd_pins jtag_axi_0/aresetn] \
    [get_bd_pins axi_ahblite_bridge_0/s_axi_aresetn] \
    [get_bd_pins pio_0/rst_ni]

  connect_bd_intf_net [get_bd_intf_pins jtag_axi_0/M_AXI] [get_bd_intf_pins axi_ahblite_bridge_0/S_AXI]

  connect_bd_net [get_bd_pins axi_ahblite_bridge_0/m_ahb_hsel]      [get_bd_pins pio_0/s_ahb_hsel_i]
  connect_bd_net [get_bd_pins axi_ahblite_bridge_0/m_ahb_htrans]    [get_bd_pins pio_0/s_ahb_htrans_i]
  connect_bd_net [get_bd_pins axi_ahblite_bridge_0/m_ahb_hwrite]    [get_bd_pins pio_0/s_ahb_hwrite_i]
  connect_bd_net [get_bd_pins axi_ahblite_bridge_0/m_ahb_hsize]     [get_bd_pins pio_0/s_ahb_hsize_i]
  connect_bd_net [get_bd_pins axi_ahblite_bridge_0/m_ahb_hburst]    [get_bd_pins pio_0/s_ahb_hburst_i]
  connect_bd_net [get_bd_pins axi_ahblite_bridge_0/m_ahb_hprot]     [get_bd_pins pio_0/s_ahb_hprot_i]
  connect_bd_net [get_bd_pins axi_ahblite_bridge_0/m_ahb_hwdata]    [get_bd_pins pio_0/s_ahb_hwdata_i]
  connect_bd_net [get_bd_pins axi_ahblite_bridge_0/m_ahb_hready]    [get_bd_pins pio_0/s_ahb_hready_in_i]
  connect_bd_net [get_bd_pins pio_0/s_ahb_hrdata_o]                 [get_bd_pins axi_ahblite_bridge_0/m_ahb_hrdata]
  connect_bd_net [get_bd_pins pio_0/s_ahb_hready_out_o]             [get_bd_pins axi_ahblite_bridge_0/m_ahb_hready]
  connect_bd_net [get_bd_pins pio_0/s_ahb_hresp_o]                  [get_bd_pins axi_ahblite_bridge_0/m_ahb_hresp]

  # Slice lower 14 bits of 32-bit m_ahb_haddr -> pio_0/s_ahb_haddr_i[13:0]
  set addr_slice [create_bd_cell -type ip -vlnv xilinx.com:ip:xlslice:1.0 xlslice_haddr]
  set_property -dict [list CONFIG.DIN_WIDTH {32} CONFIG.DIN_FROM {13} CONFIG.DIN_TO {0}] $addr_slice
  connect_bd_net [get_bd_pins axi_ahblite_bridge_0/m_ahb_haddr] [get_bd_pins xlslice_haddr/Din]
  connect_bd_net [get_bd_pins xlslice_haddr/Dout]               [get_bd_pins pio_0/s_ahb_haddr_i]

  assign_bd_address -offset 0x40000000 -range 16K -target_address_space [get_bd_addr_spaces jtag_axi_0/Data] \
    [get_bd_addr_segs axi_ahblite_bridge_0/S_AXI/Mem0]
}

# External PIO pins & IRQs
connect_bd_net $p_gpio [get_bd_pins pio_0/pio_gpio_io]
connect_bd_net [get_bd_pins pio_0/irq_o] $p_irq

validate_bd_design
save_bd_design

# 4. Generate HDL wrapper and set as top
make_wrapper -files [get_files "$proj_dir/$proj_name.srcs/sources_1/bd/pio_${bus_type}_jtag_bd/pio_${bus_type}_jtag_bd.bd"] -top
add_files -norecurse "$proj_dir/$proj_name.gen/sources_1/bd/pio_${bus_type}_jtag_bd/hdl/pio_${bus_type}_jtag_bd_wrapper.v"
set_property top "pio_${bus_type}_jtag_bd_wrapper" [current_fileset]
update_compile_order -fileset sources_1

puts "=== Project $proj_name (BUS=$bus_type) created for $part_name in $proj_dir ==="
