# G16 Memory Management Unit

## Members: 
## Koona Raghuveer, 250102051
## Kommina Chinmay Siva Satyadev,250102050
## Donga Venkata Sarvan 2510102035
## Kota Manjunath 250102052
## Saitej Pathloth 250102070


## 1. Files

| File | What it is |
|------|------------|
| `rtl/mmu.v` | the MMU (synthesizable) |
| `tb/tb_mmu.v` | self-checking testbench (T16-1 to T16-8 and the timing diagram) |
| `sw/tests/mmu_user.s` | user-mode test program (T16-9) |
| `include/rv16_defs.vh` | shared header, copied from Appendix A of the handbook (only spacing from the PDF fixed) |
| `fpga/synth_mmu.tcl` | Vivado out-of-context synthesis script |
| `doc/G16_wave.png`, `doc/G16_wave.gtkw` | waveform picture and GTKWave signal list |
| `doc/synth/` | Vivado reports used in sections 5 and 6 |
| `Makefile` | `make test`, `make vtest`, `make lint`, `make wave`, `make synth` |

## 2. Ports

All ports are the same as in the handbook. All are implemented.

| Port | Dir | Width | Description |
|------|-----|-------|-------------|
| clk, rst | in | 1 | clock, synchronous active-high reset |
| priv | in | 2 | privilege mode from csr_file |
| fetch_pc | in | 16 | PC in the IF stage |
| fetch_fault | out | 1 | fetch not allowed (combinational) |
| c_req, c_we | in | 1 | request / write from lsu |
| c_addr | in | 16 | virtual address |
| c_wdata | in | 16 | write data |
| c_be | in | 2 | byte enables |
| c_rdata | out | 16 | read data |
| c_ready | out | 1 | access finished |
| fault | out | 1 | access blocked (combinational) |
| bus_err | out | 1 | unmapped physical address |
| m_req, m_we | out | 1 | request / write to bus |
| m_addr | out | 16 | physical address |
| m_wdata | out | 16 | write data |
| m_be | out | 2 | byte enables |
| m_rdata | in | 16 | read data from bus |
| m_ready, m_err | in | 1 | ready / error from bus |
| s_req, s_we | in | 1 | register slave port (slave 5) |
| s_addr, s_wdata | in | 16 | address / write data |
| s_be | in | 2 | byte enables |
| s_rdata | out | 16 | register read data |
| s_ready | out | 1 | equal to s_req (zero wait) |
| mmu_en | out | 1 | MMU enabled (for an LED) |

## 3. Design

### Block diagram

```
            fetch_pc --> [segment select] --> [V / LIMIT / X check] -------> fetch_fault
                                   ^                    |
                                   |                    v
 slave 5 <--> [ registers: BASE, LIMIT, PERM, CTRL, FADDR, FINFO ]
                                   |                    ^
                                   v                    | capture
 c_addr ----> [segment select] --> [V / LIMIT / R,W check] --+--> fault
    |                                                        |
    +------> [ BASE + offset ] --> mux --> m_addr --> [0x84xx check]
                                    ^
                        c_addr -----+ (M-mode or MMU off)

 m_req = c_req & ~fault        c_ready = fault ? 1 : m_ready        bus_err = c_req & m_err
```

### Registers

| Address | Name | Access | Bits |
|---------|------|--------|------|
| 8400+8n | SEGn_BASE | RW | bit 0 reads 0 |
| 8402+8n | SEGn_LIMIT | RW | size in bytes |
| 8404+8n | SEGn_PERM | RW | 0 R, 1 W, 2 X, 15 V |
| 8420 | MMU_CTRL | RW | 0 EN |
| 8422 | MMU_FADDR | RO | virtual address of last fault |
| 8424 | MMU_FINFO | RO | 1:0 segment, 4 store, 5 fetch, 8 limit, 9 permission, 10 V=0, 11 MMU register |

All reset to 0. Other addresses in 0x84xx read 0 and ignore writes.

### How a data access works
1. `c_addr[15:14]` selects the segment, `c_addr[13:0]` is the offset.
2. In M-mode, or when EN=0, the physical address is the virtual address.
3. In U-mode with EN=1 we check V, then `offset < LIMIT`, then R (load) or W (store). The physical address is BASE + offset.
4. In U-mode, if the physical address is 0x84xx, the access is blocked.
5. A blocked access does not go to the bus and is answered in the same cycle.

### Design decisions
- **One reason bit per fault.** If more than one check fails, only the first one is recorded in the order V, LIMIT, permission. The MMU-register check is reported only when the segment checks pass (or translation is off).
- **LIMIT above 0x4000.** The offset is never more than 0x3FFF, so a normal comparison already treats these values like 0x4000. The register reads back the value that was written.
- **Address wrap.** BASE + offset is a 16-bit addition, so it wraps from 0xFFFF to 0.
- **Priority of faults.** If a data fault and a fetch fault happen in the same cycle, the data fault is saved because its instruction is older.
- **Fetch fault capture.** After a bad fetch the PC keeps counting (pc+4, pc+8, ...) until the trap is taken. We remember the previous fetch PC, and a following fetch fault at the same PC or PC+4 is not saved again. So FADDR keeps the first bad address. Any other faulting address is saved as a new fault.
- **fault depends on c_req.** `fault` is 1 only while there is a request, so `c_ready` is never 1 without `c_req` because of the MMU.
- **Constant 0x84.** The shared header has no macro for the MMU register page, so it is a localparam in `mmu.v`.

## 4. Verification

`make test` -> PASS (Icarus Verilog 12.0). The same testbench also passes with Verilator 5.020 (`make vtest`).

The same run without make (from the `rv16` folder):

```
iverilog -g2005 -I include -o sim tb/tb_mmu.v rtl/mmu.v
vvp sim
```

The testbench has a small bus model (RAM with selectable wait states, MMU registers, unmapped area). Register writes go through the core port and the bus into the slave port, like in the SoC.

| Test ID | What it checks | Result |
|---------|----------------|--------|
| TIMING | the timing diagram of the task sheet, cycle by cycle | PASS |
| T16-1 | reset values, read/write, byte enables, read-only and unused addresses | PASS |
| T16-2 | M-mode: identity mapping, no data or fetch faults | PASS |
| T16-3 | U-mode, EN=0: identity mapping, 0x84xx still faults | PASS |
| T16-4 | all four segments at offset 0, LIMIT-1, LIMIT; LIMIT 0, 0x4000, 0xFFFF; address wrap | PASS |
| T16-5 | R/W permission matrix with load/store, V=0, order of checks | PASS |
| T16-6 | segments mapped onto 0x8400, boundaries 0x83FE / 0x8400 / 0x84FE / 0x8500 | PASS |
| T16-7 | fetch check: V=0, X missing, limit, M-mode; FADDR/FINFO for fetch faults | PASS |
| T16-8 | same-cycle fault response, capture, data/fetch priority, bus_err | PASS |
| T16-9 | not part of the unit testbench (program `sw/tests/mmu_user.s`) | see below |
| T16-9 | `mmu_user.s` on the G23 ISS (M2) and on the core (M3) | **not yet run** |

`mmu_user.s` needs a CPU, so it is not included in the unit testbench. It still has to be run on the Group 23 ISS:



| Test in mmu_user.s | Action | Expected |
|---|---|---|
| 1-3 | allowed load, halfword store/load, byte store/load at LIMIT-1 | no trap |
| 4 | store to read-only segment 0 | cause 7, FINFO 0x0210 |
| 5 | load at LIMIT of segment 1 | cause 5, FINFO 0x0101 |
| 6 | store at LIMIT of segment 1 | cause 7, FINFO 0x0111 |
| 7 | load from invalid segment 2 | cause 5, FINFO 0x0402 |
| 8 | store to MMU_CTRL address (segment 2 invalid) | cause 7, FINFO 0x0412 |
| 9 | jump outside the code segment | cause 1, FINFO 0x0120 |
| 10-15 | MMU still works; M-mode checks physical memory | TOHOST 0x600D |

The 0x84xx protection with a valid segment is covered by T16-3 and T16-6.

Waveform: `doc/G16_wave.png` (GTKWave, 340 ns to 440 ns). Cycle 1 = 350-370 ns, cycle 2 = 370-390, cycle 3 = 390-410, cycle 4 = 410-430. The testbench changes its inputs 1 ns after the clock edge, so there is a 1 ns gap in `c_ready` at 390 ns.
### GTKWave 
![waveform](G16_wave(gtk).png)[waveform](G16_wave(gtk).png)

### Vivado
![waveform](G16_wave(vivado).png)                

### Given Timing Diagram
![waveform](G16_given_waveform.png).               

### Lint
`verilator --lint-only -Wall` gives no warnings. The bits `s_addr[15:8]` and `s_addr[0]` are not needed, so they are connected to a dummy wire `unused_bits` to show this is intentional.

## 5. Synthesis (out of context, Basys 3, 50 MHz)

- Vivado 2026.1, part xc7a35tcpg236-1 (speed grade -1)
- design state: synthesized (not placed and routed).  
- Constraints: 20 ns clock, input delay 1.000 ns, output delay 0.

| LUT | FF | LUTRAM | BRAM | DSP | worst path (ns) | path description |
|-----|----|--------|------|-----|-----------------|------------------|
| 248 | 182 | 0 | 0 | 0 | 6.838 | `seg_base_reg[0][2]` -> segment mux -> BASE + offset adder -> 0x84xx / fault logic -> `c_ready` |

- Number of latches reported by Vivado: **0**. All 182 registers are flip-flops (FDRE) with synchronous reset.
- Timing is met at 50 MHz (20 ns): worst slack **+12.154 ns**.
- Worst path: 8 logic levels (3 CARRY4, 2 LUT2, 1 LUT5, 2 LUT6); logic 2.330 ns (34 %), routing 4.508 ns (66 %). The routing delays are Vivado estimates because the design is not placed yet.
- The LUT count is the post-synthesis value. Vivado notes that it is usually lower after implementation.

Reports: `doc/synth/utilization.txt`, `doc/synth/path_worst.txt`.

## 6. Task-specific item: translation delay

The path `c_addr -> m_addr -> bus decoder` is part of the critical path of the MEM stage. Inside the MMU, `c_addr[15:14]` selects the segment registers, a 16-bit adder forms BASE + offset, and a multiplexer selects the translated or untranslated address. `m_req` also needs the 0x84xx check on the translated address and the fault logic.

| Path | Data path delay (ns) | Slack (ns) | Logic levels | Report |
|------|----------------------|------------|--------------|--------|
| c_addr -> m_addr | 4.569 | 14.396 | 6 | `doc/synth/path_caddr_to_maddr.txt` |
| c_addr -> m_req | 6.208 | 12.757 | 8 | `doc/synth/path_caddr_to_mreq.txt` |

The measured `c_addr -> m_req` path starts at `c_addr[14]`, goes through the segment multiplexer, three CARRY4 stages of the adder, the 0x84xx / fault logic and the final gate of `m_req` (logic 1.703 ns, routing 4.505 ns). The longest `c_addr -> m_addr` path ends at `m_addr[12]`: segment multiplexer, three CARRY4 stages of the adder and the output multiplexer (logic 1.536 ns, routing 3.033 ns). `m_req` is slower because of the extra 0x84xx and fault logic. The 1.000 ns input delay is included in the slack but not in the data path delay.

The bus decoder belongs to Group 15. Its delay is not included and has to be added after integration.

## 7.Layout (SkyWater SKY130, sky130_fd_sc_hd, OpenLane 2)

Top module: mmu. Clock: 20 ns. Input/output delay: 4 ns.
FP_SIZING = relative, FP_CORE_UTIL = 40, PL_TARGET_DENSITY_PCT = 45.

| Item | Value |
|---|---|
| Die area | 34880.5 um2 (181.48 x 192.20 um) |
| Core area | 28702.5 um2 |
| Standard cell area (without fill) | 15080.7 um2 |
| Final utilization | 52.5 % |
| Standard cells (without fill) | 2457, including 182 flip-flops, 924 antenna diodes, 416 tap cells |
| Routed wire length | 39895 um |
| Total power (nom_tt) | 0.87 mW |
| Setup / hold slack (nom_tt) | +7.285 ns / +0.479 ns |
| Worst setup / hold slack (all corners) | +1.681 ns / +0.300 ns |
| Magic DRC / LVS / antenna violations | 0 / 0 / 0 |

![GDS layout](G_16_Layout.png)

## 8. Known issues
- The testbench does not instantiate the Group 14 `bus_checker`
- `mmu_user.s` has not been run on the G23 assembler/ISS or on the full core.
- The MMU has no "valid fetch" input. A wrongly predicted (later cancelled) fetch from a forbidden address also updates FADDR/FINFO. The trap handler gets the correct address from `mtval`.
- For the same reason, if the program really jumps to exactly PC+4 of an earlier faulting fetch in the very next cycle, it is treated as the same fault.
