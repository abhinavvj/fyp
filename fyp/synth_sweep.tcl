# Automated exact and approximate accelerator synthesis

set root [file dirname [file normalize [info script]]]
set src "$root/fyp.srcs/sources_1/new"
set out "$root/synthesis_results"

file mkdir $out

# Obtain the FPGA part from the existing project.
open_project -read_only "$root/fyp.xpr"
set part [get_property PART [current_project]]
close_project

puts "TARGET FPGA: $part"

set_param general.maxThreads 2

# Identical timing constraints for every configuration.
set xdc "$out/benchmark.xdc"

set fp [open $xdc w]

puts $fp {
    create_clock -name sys_clk -period 10.000 [get_ports clk]

    set inputs [get_ports -filter {
        DIRECTION == IN && NAME != clk && NAME != rst_n
    }]

    set_input_delay -clock sys_clk 0.0 $inputs

    set_output_delay -clock sys_clk 0.0 \
        [get_ports -filter {DIRECTION == OUT}]

    set_false_path -from [get_ports rst_n]
}

close $fp

set configs {
    {0 2 exact}
    {1 2 A_L2}
    {1 3 A_L3}
    {1 4 A_L4}
    {1 5 A_L5}
    {1 6 A_L6}
    {2 2 B_L2}
    {2 3 B_L3}
    {2 4 B_L4}
    {2 5 B_L5}
    {2 6 B_L6}
}

foreach cfg $configs {

    lassign $cfg mode lsbs name

    puts "========================================"
    puts "SYNTHESIZING $name"
    puts "MODE=$mode LSBS=$lsbs"
    puts "========================================"

    set dir "$out/$name"
    file mkdir $dir

    create_project -in_memory -part $part sweep_$name

    read_verilog [list \
        "$src/full_adder.v" \
        "$src/csa_3to2.v" \
        "$src/csa_3to2_approx.v" \
        "$src/wallace_mac.v" \
        "$src/ctrl_fsm.v" \
        "$src/mac_accel_top.v" \
    ]

    read_xdc $xdc

    synth_design \
        -top mac_accel_top \
        -part $part \
        -mode out_of_context \
        -generic DATA_WIDTH=8 \
        -generic ACC_WIDTH=32 \
        -generic NUM_MACS=16 \
        -generic APPROX_MODE=$mode \
        -generic APPROX_LSBS=$lsbs

    report_utilization \
        -file "$dir/utilization.rpt"

    report_utilization -hierarchical \
        -file "$dir/hierarchical_utilization.rpt"

    report_timing_summary \
        -file "$dir/timing.rpt"

    report_power \
        -file "$dir/power.rpt"

    puts "COMPLETED: $name"

    close_project
}

puts "ALL 11 SYNTHESIS RUNS COMPLETED"

exit