# Out-of-context synthesis of mmu.v at 50 MHz (Group 16)
# Run from the rv16 folder:
#     vivado -mode batch -source fpga/synth_mmu.tcl
# For ZCU104 instead of Basys 3:
#     vivado -mode batch -source fpga/synth_mmu.tcl -tclargs xczu7ev-ffvc1156-2-e

set part xc7a35tcpg236-1
if {$argc > 0} { set part [lindex $argv 0] }
set out synth_out
file mkdir $out

read_verilog rtl/mmu.v

synth_design -top mmu -part $part -mode out_of_context -include_dirs include

# 20 ns clock, input delay 1 ns, output delay 0. With these delays the
# combinational paths (for example c_addr -> m_addr) are also timed.
create_clock -period 20.000 -name clk [get_ports clk]
set data_inputs [filter [all_inputs] {NAME != clk}]
set_input_delay  -clock clk 1.000 $data_inputs
set_output_delay -clock clk 0.000 [all_outputs]

report_utilization    -file $out/utilization.txt
report_timing_summary -file $out/timing_summary.txt
report_timing -max_paths 1 -file $out/path_worst.txt
report_timing -from [get_ports {c_addr[*]}] -to [get_ports {m_addr[*]}] \
              -max_paths 1 -file $out/path_caddr_to_maddr.txt
report_timing -from [get_ports {c_addr[*]}] -to [get_ports m_req] \
              -max_paths 1 -file $out/path_caddr_to_mreq.txt

set latches [llength [get_cells -hierarchical -quiet -filter {REF_NAME =~ LD*}]]
puts "Number of latches: $latches"
puts "Reports are in the folder $out"
