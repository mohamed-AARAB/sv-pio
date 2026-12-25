# Generic FPGA Timing Constraints (XDC) for ahb5_pio_top
# Target clock: 200.0 MHz (5.0 ns)

create_clock -name clk_i -period 5.0 [get_ports clk_i]

# Asynchronous reset input
set_false_path -from [get_ports rst_ni]

# Default I/O budgets (adjust when integrating into top-level SoC/board wrapper)
set_input_delay  -clock clk_i [expr 5.0 * 0.20] [get_ports {hsel_i htrans_i[*] hready_i hwrite_i hsize_i[*] hburst_i[*] hprot_i[*] haddr_i[*] hwdata_i[*]}]
set_output_delay -clock clk_i [expr 5.0 * 0.20] [get_ports {hrdata_o[*] hreadyout_o hresp_o irq_o}]
