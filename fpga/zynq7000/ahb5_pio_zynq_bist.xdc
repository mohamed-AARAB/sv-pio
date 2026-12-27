# ==============================================================================
# Xilinx Zynq-7010 (xc7z010clg400-1) XDC Constraints for AHB5 PIO Hardware BIST
# Target Boards: Zybo, Arty Z7-10, Cora Z7-10
# ==============================================================================

# 100 MHz Primary Clock Constraint
create_clock -period 10.000 -name sys_clk [get_ports clk_i]

# --- Pin Mapping Templates (Uncomment matching your target board) ---

# System Clock (100 MHz)
# set_property -dict { PACKAGE_PIN K17   IOSTANDARD LVCMOS33 } [get_ports { clk_i }];

# Active-Low Reset Pushbutton (e.g., BTN0)
# set_property -dict { PACKAGE_PIN P16   IOSTANDARD LVCMOS33 } [get_ports { rst_ni }];

# BIST Status LEDs
# set_property -dict { PACKAGE_PIN M14   IOSTANDARD LVCMOS33 } [get_ports { bist_done_o }];   # LD0
# set_property -dict { PACKAGE_PIN M15   IOSTANDARD LVCMOS33 } [get_ports { bist_pass_o }];   # LD1
# set_property -dict { PACKAGE_PIN G14   IOSTANDARD LVCMOS33 } [get_ports { bist_fail_o }];   # LD2

# PIO Heartbeat LED & PMOD Header Outputs
# set_property -dict { PACKAGE_PIN D18   IOSTANDARD LVCMOS33 } [get_ports { pio_heartbeat_o }]; # LD3
# set_property -dict { PACKAGE_PIN Y16   IOSTANDARD LVCMOS33 } [get_ports { pio_pmod_o[0] }];  # PMOD JA1
# set_property -dict { PACKAGE_PIN V12   IOSTANDARD LVCMOS33 } [get_ports { pio_pmod_o[1] }];  # PMOD JA2
# set_property -dict { PACKAGE_PIN W16   IOSTANDARD LVCMOS33 } [get_ports { pio_pmod_o[2] }];  # PMOD JA3
# set_property -dict { PACKAGE_PIN J15   IOSTANDARD LVCMOS33 } [get_ports { pio_pmod_o[3] }];  # PMOD JA4
