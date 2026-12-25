
    create_clock -name sys_clk -period 10.000 [get_ports clk]

    set inputs [get_ports -filter {
        DIRECTION == IN && NAME != clk && NAME != rst_n
    }]

    set_input_delay -clock sys_clk 0.0 $inputs

    set_output_delay -clock sys_clk 0.0  [get_ports -filter {DIRECTION == OUT}]

    set_false_path -from [get_ports rst_n]

