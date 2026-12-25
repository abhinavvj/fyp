set root [file dirname [file normalize [info script]]]
set src [file join $root fyp.srcs sources_1 new]

foreach f {
    full_adder.v
    csa_3to2.v
    csa_3to2_approx.v
    wallace_mac.v
    ctrl_fsm.v
    mac_accel_top.v
    operand_bram.v
    mac_accel_mem_wrapper.v
} {
    read_verilog [file join $src $f]
}

synth_design \
    -top mac_accel_mem_wrapper \
    -part xc7k70tfbv676-1

report_utilization -file utilization.rpt
report_utilization -hierarchical -file utilization_hier.rpt

set brams [get_cells -hierarchical -filter {REF_NAME =~ RAMB*}]

puts "BRAM primitive count: [llength $brams]"

foreach c $brams {
    puts "$c : [get_property REF_NAME $c]"
}