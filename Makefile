# Makefile for Group 16 (MMU)
#   make test    - run the testbench with Icarus Verilog
#   make vtest   - run the same testbench with Verilator
#   make lint    - lint mmu.v (and check it compiles with iverilog -Wall)
#   make wave    - open the waveform in GTKWave (timing diagram view)
#   make synth   - Vivado out-of-context synthesis (needs Vivado)
#   make clean

SRC = tb/tb_mmu.v rtl/mmu.v

.PHONY: test vtest lint wave synth clean

test:
	iverilog -g2005 -I include -o sim $(SRC)
	vvp sim

vtest:
	verilator --binary --timing --trace -Wno-fatal -Wno-WIDTH -Iinclude --top-module tb_mmu $(SRC) --Mdir obj_dir -o vsim
	./obj_dir/vsim

lint:
	verilator --lint-only -Wall -Iinclude rtl/mmu.v
	iverilog -g2005 -Wall -I include -o sim_lint rtl/mmu.v
	@echo "lint finished"

wave: test
	gtkwave tb_mmu.vcd doc/G16_wave.gtkw

synth:
	vivado -mode batch -source fpga/synth_mmu.tcl -nojournal -log synth_mmu.log

clean:
	rm -rf sim sim_lint obj_dir tb_mmu.vcd synth_out synth_mmu.log .Xil
