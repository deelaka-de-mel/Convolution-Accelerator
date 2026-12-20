create_clock -name CLOCK_50 -period 20.000 [get_ports {CLOCK_50}]
# This project uses a single synchronous 50 MHz clock domain. UART_RXD is
# asynchronous and synchronized by two flip-flops in uart_rx.sv.
set_false_path -from [get_ports {UART_RXD}] -to [get_registers {*|u_rx|rx_meta}]

# Slide switches cross into the 50 MHz domain through two flip-flops.
set_false_path -from [get_ports {SW[*]}] -to [get_registers {*|switch_meta*}]

