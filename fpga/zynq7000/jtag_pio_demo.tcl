# ==============================================================================
# Vivado Hardware Manager TCL script for AHB5 PIO Demo via JTAG-to-AXI
# Base Address: 0x40000000
# ==============================================================================

set base_addr 0x40000000

puts "=== 1. Checking DBG_CFGINFO (+0x044) ==="
create_hw_axi_txn read_cfginfo [get_hw_axis hw_axi_1] -address [expr {$base_addr + 0x044}] -type read
run_hw_axi read_cfginfo
set cfginfo [get_property DATA [get_hw_axi_txn read_cfginfo]]
puts "DBG_CFGINFO read value: $cfginfo"

if {$cfginfo ne "10200404"} {
    puts "WARNING: DBG_CFGINFO does not match expected 0x10200404 (RP2350 PIO v1)"
} else {
    puts "SUCCESS: RP2350 PIO v1 confirmed!"
}

puts "=== 2. Loading PIO Program into INSTR_MEM0 & INSTR_MEM1 ==="
# Instruction 0: 0xE001 (set pins, 1)
create_hw_axi_txn write_imem0 [get_hw_axis hw_axi_1] -address [expr {$base_addr + 0x048}] -data 0x0000E001 -type write
run_hw_axi write_imem0

# Instruction 1: 0xE000 (set pins, 0)
create_hw_axi_txn write_imem1 [get_hw_axis hw_axi_1] -address [expr {$base_addr + 0x04C}] -data 0x0000E000 -type write
run_hw_axi write_imem1

puts "=== 3. Configuring SM0 Pin Directions (set pindirs, 1 -> 0xE081) ==="
create_hw_axi_txn write_sm0_instr [get_hw_axis hw_axi_1] -address [expr {$base_addr + 0x0D8}] -data 0x0000E081 -type write
run_hw_axi write_sm0_instr

puts "=== 4. Configuring SM0 PINCTRL, EXECCTRL, and CLKDIV ==="
# SM0_PINCTRL (+0x0DC): set_count=1, out_count=1
create_hw_axi_txn write_sm0_pinctrl [get_hw_axis hw_axi_1] -address [expr {$base_addr + 0x0DC}] -data 0x00000100 -type write
run_hw_axi write_sm0_pinctrl

# SM0_EXECCTRL (+0x0CC): wrap_top=1, wrap_bottom=0
create_hw_axi_txn write_sm0_exec [get_hw_axis hw_axi_1] -address [expr {$base_addr + 0x0CC}] -data 0x00010000 -type write
run_hw_axi write_sm0_exec

# SM0_CLKDIV (+0x0C8): divider = 100.0 (0x00640000) -> 500 kHz square wave on 100MHz clock
create_hw_axi_txn write_sm0_clkdiv [get_hw_axis hw_axi_1] -address [expr {$base_addr + 0x0C8}] -data 0x00640000 -type write
run_hw_axi write_sm0_clkdiv
# Note: For slower LED blink visible to the naked eye, use e.g. 0x00F42400 (div 1,000,000 -> 50 Hz toggle)

puts "=== 5. Enabling State Machine 0 via CTRL (+0x000) ==="
# Enable SM0: bit 0 (SM0_EN) = 1, bit 8 (SM0_RESTART) = 1 -> 0x00000101
create_hw_axi_txn write_ctrl [get_hw_axis hw_axi_1] -address [expr {$base_addr + 0x000}] -data 0x00000101 -type write
run_hw_axi write_ctrl

puts "=== PIO Demo successfully initiated! Check GPIO0 with a logic analyzer or oscilloscope. ==="
