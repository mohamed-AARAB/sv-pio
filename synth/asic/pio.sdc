# Synopsys Design Constraints (SDC) for pio_ahb5_top (ASIC / OpenSTA / LibreLane)
# Target clock: 200.0 MHz (5.0 ns)

create_clock -name clk_i -period 5.0 [get_ports clk_i]

set_clock_uncertainty 0.25 [get_clocks clk_i]
set_clock_transition  0.15 [get_clocks clk_i]

# Constrain all non-clock inputs/outputs to 20% of clock period
set io_delay [expr 5.0 * 0.20]
set_input_delay  $io_delay -clock clk_i [remove_from_collection [all_inputs] [get_ports {clk_i rst_ni}]]
set_output_delay $io_delay -clock clk_i [all_outputs]

# Asynchronous reset path
set_false_path -from [get_ports rst_ni]
