# ==============================================================================
# Constraints for ahb5_pio on Zynq-7000 / Generic FPGA
# ==============================================================================

# Clock constraint (100 MHz system clock)
create_clock -period 10.000 -name sys_clk [get_ports clk_i]

# Asynchronous reset false path
set_false_path -from [get_ports rst_ni]

# GPIO false paths
set_false_path -from [get_ports pio_gpio_io[*]]
set_false_path -to [get_ports pio_gpio_io[*]]

# ==============================================================================
# Pin Assignment Templates (Uncomment and customize for your target board)
# ==============================================================================
# set_property PACKAGE_PIN H16 [get_ports clk_i]
# set_property IOSTANDARD LVCMOS33 [get_ports clk_i]
#
# set_property PACKAGE_PIN V16 [get_ports rst_ni]
# set_property IOSTANDARD LVCMOS33 [get_ports rst_ni]
#
# # 16 GPIO Pins Example (e.g., Digilent PYNQ-Z1 / ZedBoard / Cora Z7 headers)
# set_property PACKAGE_PIN Y18  [get_ports {pio_gpio_io[0]}]
# set_property PACKAGE_PIN Y19  [get_ports {pio_gpio_io[1]}]
# set_property PACKAGE_PIN W18  [get_ports {pio_gpio_io[2]}]
# set_property PACKAGE_PIN W19  [get_ports {pio_gpio_io[3]}]
# set_property PACKAGE_PIN N18  [get_ports {pio_gpio_io[4]}]
# set_property PACKAGE_PIN P19  [get_ports {pio_gpio_io[5]}]
# set_property PACKAGE_PIN U14  [get_ports {pio_gpio_io[6]}]
# set_property PACKAGE_PIN U15  [get_ports {pio_gpio_io[7]}]
# set_property PACKAGE_PIN U18  [get_ports {pio_gpio_io[8]}]
# set_property PACKAGE_PIN U19  [get_ports {pio_gpio_io[9]}]
# set_property PACKAGE_PIN W14  [get_ports {pio_gpio_io[10]}]
# set_property PACKAGE_PIN Y14  [get_ports {pio_gpio_io[11]}]
# set_property PACKAGE_PIN T11  [get_ports {pio_gpio_io[12]}]
# set_property PACKAGE_PIN T10  [get_ports {pio_gpio_io[13]}]
# set_property PACKAGE_PIN V12  [get_ports {pio_gpio_io[14]}]
# set_property PACKAGE_PIN W13  [get_ports {pio_gpio_io[15]}]
#
# set_property IOSTANDARD LVCMOS33 [get_ports {pio_gpio_io[*]}]
