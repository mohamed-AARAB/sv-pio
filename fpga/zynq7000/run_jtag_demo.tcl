# ==============================================================================
# Vivado Hardware Manager TCL script: Live PIO Demo via JTAG-to-AXI
# Base Address: 0x40000000 (16 KB window covering RP2xxx atomic aliases)
# ==============================================================================

set base_addr 0x40000000
set axi       [get_hw_axis hw_axi_1]

proc pio_read {axi base off name} {
  set addr_hex [format "%08x" [expr {$base + $off}]]
  create_hw_axi_txn $name $axi -address $addr_hex -type read -force
  run_hw_axi $name
  return [get_property DATA [get_hw_axi_txn $name]]
}

proc pio_write {axi base off data_hex name} {
  set addr_hex [format "%08x" [expr {$base + $off}]]
  create_hw_axi_txn $name $axi -address $addr_hex -data $data_hex -type write -force
  run_hw_axi $name
}

puts "=== 1. Checking DBG_CFGINFO (+0x044) ==="
set cfginfo [pio_read $axi $base_addr 0x044 rd_cfginfo]
puts "DBG_CFGINFO = 0x$cfginfo"
if {[string tolower $cfginfo] ne "10200404"} {
  puts "ERROR: Expected 0x10200404 (RP2350 PIO v1), got 0x$cfginfo"
  return
}
puts "PASS: RP2350 PIO v1 confirmed!"

puts "=== 2. Loading 2-instruction square-wave program into INSTR_MEM0..1 ==="
pio_write $axi $base_addr 0x048 0000e001 wr_imem0 ;# 0: set pins, 1
pio_write $axi $base_addr 0x04c 0000e000 wr_imem1 ;# 1: set pins, 0

puts "=== 3. Configuring SM0 PINCTRL, EXECCTRL, CLKDIV & forcing SET PINDIRS, 1 ==="
# SM0_PINCTRL (+0x0DC): set_count=1 (bit 26), set_base=0 -> 0x04000000
pio_write $axi $base_addr 0x0dc 04000000 wr_pinctrl
# Force `set pindirs, 1` (0xE081) via SM0_INSTR (+0x0D8)
pio_write $axi $base_addr 0x0d8 0000e081 wr_pindirs
# SM0_EXECCTRL (+0x0CC): wrap_top=1 (bit 12), wrap_bottom=0 -> 0x00001000
pio_write $axi $base_addr 0x0cc 00001000 wr_execctrl
# SM0_CLKDIV (+0x0C8): div_int=100 (0x00640000) -> 500 kHz square wave at 100 MHz
# (For slow ~763 Hz toggle use 0x00000000 = div 65536)
pio_write $axi $base_addr 0x0c8 00640000 wr_clkdiv
# Reset PC to 0 via forced `jmp 0`
pio_write $axi $base_addr 0x0d8 00000000 wr_jmp0

puts "=== 4. Enabling SM0 via CTRL (+0x000 = 0x00000101) ==="
pio_write $axi $base_addr 0x000 00000101 wr_ctrl

puts "=== Done! Probe pio_gpio_io[0] with a logic analyzer or oscilloscope. ==="
