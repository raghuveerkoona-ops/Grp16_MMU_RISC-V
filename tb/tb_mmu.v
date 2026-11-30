// tb_mmu.v : self-checking testbench for mmu.v (Group 16)

`default_nettype none
`timescale 1ns / 1ps

// The testbench contains a small model of the bus (RAM, MMU registers and
// unmapped area), so registers are written the same way as in the real SoC:
// M-mode store -> MMU core side -> bus -> MMU slave port

`include "rv16_defs.vh"

module tb_mmu;

    // DUT Signals
    reg         clk, rst;
    reg  [1:0]  priv;
    reg  [15:0] fetch_pc;
    wire        fetch_fault;
    reg         c_req, c_we;
    reg  [15:0] c_addr, c_wdata;
    reg  [1:0]  c_be;
    wire [15:0] c_rdata;
    wire        c_ready, fault, bus_err;
    wire        m_req, m_we;
    wire [15:0] m_addr, m_wdata;
    wire [1:0]  m_be;
    reg  [15:0] m_rdata;
    reg         m_ready, m_err;
    wire        s_req;
    wire [15:0] s_rdata;
    wire        s_ready, mmu_en;

    // Register Addresses
    localparam [15:0] A_CTRL  = 16'h8420;
    localparam [15:0] A_FADDR = 16'h8422;
    localparam [15:0] A_FINFO = 16'h8424;

    // PERM values
    localparam [15:0] P_V = 16'h8000;
    localparam [15:0] P_R = 16'h0001;
    localparam [15:0] P_W = 16'h0002;
    localparam [15:0] P_X = 16'h0004;

    // Testbench Variables
    integer errors;
    integer wait_states;              // wait states of the RAM model
    integer wait_cnt;
    integer i, n, p, k;
    reg     exp_en;                   // expected value of mmu_en
    reg [15:0] lim, base;
    reg [15:0] ram [0:16383];         // 32 KB data RAM: 16384 x 16 bits

    // DUT Instantiation
    mmu dut (
        .clk(clk), .rst(rst), .priv(priv),
        .fetch_pc(fetch_pc), .fetch_fault(fetch_fault),
        .c_req(c_req), .c_we(c_we), .c_addr(c_addr), .c_wdata(c_wdata),
        .c_be(c_be), .c_rdata(c_rdata), .c_ready(c_ready), .fault(fault),
        .bus_err(bus_err),
        .m_req(m_req), .m_we(m_we), .m_addr(m_addr), .m_wdata(m_wdata),
        .m_be(m_be), .m_rdata(m_rdata), .m_ready(m_ready), .m_err(m_err),
        .s_req(s_req), .s_we(m_we), .s_addr(m_addr), .s_wdata(m_wdata),
        .s_be(m_be), .s_rdata(s_rdata), .s_ready(s_ready), .mmu_en(mmu_en)
    );

    // Simple Bus Model
    wire is_ram      = (m_addr[15] == 1'b0);
    wire is_mmu      = (m_addr[15:8] == 8'h84);
    wire is_unmapped = (m_addr >= 16'h8500);

    assign s_req = m_req & is_mmu;

    always @(*) begin
        m_rdata = 16'd0;
        m_ready = 1'b0;
        m_err   = 1'b0;
        if (m_req) begin
            if (is_ram) begin
                m_ready = (wait_cnt >= wait_states);
                m_rdata = ram[m_addr[14:1]];
            end else if (is_mmu) begin
                m_ready = s_ready;
                m_rdata = s_rdata;
            end else if (is_unmapped) begin
                m_ready = 1'b1;
                m_err   = 1'b1;
            end else begin
                m_ready = 1'b1;       // other peripherals
            end
        end
    end

    always @(posedge clk) begin
        if (m_req && is_ram && !m_ready)
            wait_cnt <= wait_cnt + 1;
        else
            wait_cnt <= 0;
        if (m_req && is_ram && m_ready && m_we) begin
            if (m_be[0]) ram[m_addr[14:1]][7:0]  <= m_wdata[7:0];
            if (m_be[1]) ram[m_addr[14:1]][15:8] <= m_wdata[15:8];
        end
    end

    // 50 MHz clock
    initial clk = 1'b0;
    always #10 clk = ~clk;

    
    // Helper Tasks
    
    // 1.compare one value with the expected value
    task check(input [159:0] name, input [15:0] got, input [15:0] expected);
        begin
            if (got !== expected) begin
                errors = errors + 1;
                $display("  ERROR t=%0t %0s: got %h, expected %h (priv=%b c_addr=%h fetch_pc=%h)",
                         $time, name, got, expected, priv, c_addr, fetch_pc);
            end
        end
    endtask

    task do_reset;
        begin
            @(posedge clk); #1;
            rst = 1'b1; priv = `PRIV_M; fetch_pc = 16'd0;
            c_req = 0; c_we = 0; c_addr = 0; c_wdata = 0; c_be = 2'b11;
            wait_states = 0;
            repeat (2) @(posedge clk);
            #1 rst = 1'b0;
            exp_en = 1'b0;
        end
    endtask

    // 2.check every output when there is no request
    task check_idle(input exp_ff);
        begin
            check("fault",       fault,       0);
            check("m_req",       m_req,       0);
            check("c_ready",     c_ready,     0);
            check("bus_err",     bus_err,     0);
            check("s_req",       s_req,       0);
            check("s_ready",     s_ready,     0);
            check("fetch_fault", fetch_fault, exp_ff);
            check("mmu_en",      mmu_en,      exp_en);
            check("m_we",        m_we,        c_we);
            check("m_wdata",     m_wdata,     c_wdata);
            check("m_be",        m_be,        c_be);
            check("c_rdata",     c_rdata,     0);
        end
    endtask

    // 3.check every output while a request is active
    task check_active(input exp_fault, input [15:0] exp_paddr);
        reg exp_slave, exp_unmapped, exp_ready;
        begin
            exp_slave    = !exp_fault && (exp_paddr[15:8] == 8'h84);
            exp_unmapped = !exp_fault && (exp_paddr >= 16'h8500);
            if (exp_fault || !(exp_paddr[15] == 1'b0))
                exp_ready = 1'b1;
            else
                exp_ready = (wait_cnt >= wait_states);

            check("fault",   fault,   exp_fault);
            check("m_req",   m_req,   !exp_fault);
            check("c_ready", c_ready, exp_ready);
            check("bus_err", bus_err, exp_unmapped);
            check("s_req",   s_req,   exp_slave);
            check("s_ready", s_ready, exp_slave);
            check("mmu_en",  mmu_en,  exp_en);
            check("m_we",    m_we,    c_we);
            check("m_wdata", m_wdata, c_wdata);
            check("m_be",    m_be,    c_be);
            if (!exp_fault) begin
                check("m_addr", m_addr, exp_paddr);
                if (exp_paddr[15] == 1'b0 && exp_ready && !c_we)
                    check("c_rdata", c_rdata, ram[exp_paddr[14:1]]);
                if (exp_slave)
                    check("c_rdata", c_rdata, s_rdata);
                if (exp_unmapped)
                    check("c_rdata", c_rdata, 0);
            end
        end
    endtask

    // 4.one complete load or store from the core side
    task access(input [1:0] mode, input we, input [15:0] vaddr,
                input [15:0] wdata, input [1:0] be,
                input exp_fault, input [15:0] exp_paddr);
        reg done;
        integer cycles;
        begin
            cycles = 0;
            @(posedge clk); #1;
            priv = mode; c_req = 1; c_we = we; c_addr = vaddr;
            c_wdata = wdata; c_be = be;
            done = 0;
            while (!done) begin
                #8;
                check_active(exp_fault, exp_paddr);
                check("fetch_fault", fetch_fault, dut_ff_expected(mode));
                cycles = cycles + 1;
                done = (c_ready !== 1'b0) || (cycles == 20);   
                @(posedge clk); #1;
            end
            c_req = 0; c_we = 0; priv = `PRIV_M;
        end
    endtask

    // During data tests fetch_pc stays at 0. The expected fetch_fault is
    // set by each test in this variable (only used in U-mode).
    reg exp_data_test_ff;
    function dut_ff_expected(input [1:0] mode);
        dut_ff_expected = (mode == `PRIV_U) ? (exp_data_test_ff & exp_en) : 1'b0;
    endfunction

    // 5.halfword load/store shortcuts
    task load(input [1:0] mode, input [15:0] vaddr, input exp_fault, input [15:0] exp_paddr);
        access(mode, 1'b0, vaddr, 16'h0000, 2'b11, exp_fault, exp_paddr);
    endtask

    task store(input [1:0] mode, input [15:0] vaddr, input [15:0] data,
               input exp_fault, input [15:0] exp_paddr);
        access(mode, 1'b1, vaddr, data, 2'b11, exp_fault, exp_paddr);
    endtask

    // 6.register write in M-mode (halfword)
    task wr_reg(input [15:0] addr, input [15:0] data);
        begin
            access(`PRIV_M, 1'b1, addr, data, 2'b11, 1'b0, addr);
            if (addr == A_CTRL) exp_en = data[0];
            #1 check("mmu_en", mmu_en, exp_en);
        end
    endtask

    // 7.register write in M-mode (one byte)
    task wr_byte(input [15:0] addr, input [7:0] data);
        begin
            access(`PRIV_M, 1'b1, addr, {data, data}, addr[0] ? 2'b10 : 2'b01, 1'b0, addr);
            if (addr == A_CTRL) exp_en = data[0];
        end
    endtask

    // 8.register read in M-mode and compare
    task rd_reg(input [15:0] addr, input [15:0] expected);
        begin
            @(posedge clk); #1;
            priv = `PRIV_M; c_req = 1; c_we = 0; c_addr = addr; c_be = 2'b11; c_wdata = 0;
            #8;
            check_active(1'b0, addr);
            check("fetch_fault", fetch_fault, 0);
            check("register",    c_rdata,     expected);
            check("s_rdata",     s_rdata,     expected);
            @(posedge clk); #1;
            c_req = 0;
        end
    endtask

    // 9.set all three registers of one segment
    task set_seg(input integer s, input [15:0] b, input [15:0] l, input [15:0] perm);
        begin
            wr_reg(16'h8400 + 8*s, b);
            wr_reg(16'h8402 + 8*s, l);
            wr_reg(16'h8404 + 8*s, perm);
        end
    endtask

    task check_fault_regs(input [15:0] exp_faddr, input [15:0] exp_finfo);
        begin
            rd_reg(A_FADDR, exp_faddr);
            rd_reg(A_FINFO, exp_finfo);
        end
    endtask

    // 10. one fetch cycle: check fetch_fault, then let the clock edge capture it
    task fetch(input [1:0] mode, input [15:0] pc, input exp_ff);
        begin
            @(posedge clk); #1;
            priv = mode; fetch_pc = pc;
            #8 check_idle(exp_ff);
            @(posedge clk); #1;
            priv = `PRIV_M;
        end
    endtask

    
    // Tests(T1-T8)
    
    initial begin
        $dumpfile("tb_mmu.vcd");
        $dumpvars(0, tb_mmu);

        errors = 0;
        wait_cnt = 0;
        exp_data_test_ff = 0;
        for (i = 0; i < 16384; i = i + 1)
            ram[i] = i[15:0] ^ 16'hA5A5;
            #100;
        do_reset;

        
        // Timing diagram of the task sheet (used for the waveform picture)
    
        $display("TIMING : timing diagram of task 16");
        set_seg(0, 16'h4000, 16'h1000, P_V | P_R | P_W | P_X); // X so that fetch is allowed
        set_seg(1, 16'h5000, 16'h1000, P_V | P_R);
        wr_reg(A_CTRL, 16'h0001);
        @(posedge clk); #1;               // cycle 1
        wait_states = 1;
        priv = `PRIV_U; c_req = 1; c_we = 0; c_addr = 16'h0010; c_be = 2'b11; c_wdata = 0;
        #8;
        check_active(1'b0, 16'h4010);
        check("m_ready", m_ready, 0);
        check("c_ready", c_ready, 0);
        @(posedge clk); #9;               // cycle 2
        check_active(1'b0, 16'h4010);
        check("m_ready", m_ready, 1);
        check("c_ready", c_ready, 1);
        @(posedge clk); #1;               // cycle 3
        c_we = 1; c_addr = 16'h4002; c_wdata = 16'h1234;
        #8;
        check_active(1'b1, 16'h0000);
        check("m_ready", m_ready, 0);
        check("fetch_fault", fetch_fault, 0);
        @(posedge clk); #1;               // cycle 4
        c_req = 0; c_we = 0;
        #8 check_idle(1'b0);
        @(posedge clk); #1;
        priv = `PRIV_M; wait_states = 0;
        check_fault_regs(16'h4002, 16'h0211);   // segment 1, store, permission

        // T1
        $display("T16-1 : register read/write, byte enables, reset values, read-only");
        do_reset;
        #1 check_idle(1'b0);

        // Reset Values
        for (i = 16'h8400; i <= 16'h8426; i = i + 2)
            rd_reg(i[15:0], 16'h0000);

        // Write all ones: only the existing bits must remain
        for (n = 0; n < 4; n = n + 1) begin
            set_seg(n, 16'hFFFF, 16'hFFFF, 16'hFFFF);
            rd_reg(16'h8400 + 8*n, 16'hFFFE);
            rd_reg(16'h8402 + 8*n, 16'hFFFF);
            rd_reg(16'h8404 + 8*n, 16'h8007);
        end
        wr_reg(A_CTRL, 16'hFFFF);
        rd_reg(A_CTRL, 16'h0001);
        wr_reg(A_CTRL, 16'hFFFE);
        rd_reg(A_CTRL, 16'h0000);

        // Every register keeps its own value
        for (n = 0; n < 4; n = n + 1)
            set_seg(n, 16'h1110 + n*16'h1000, 16'h0220 + n, (n[0] ? 16'h8001 : 16'h0006));
        for (n = 0; n < 4; n = n + 1) begin
            rd_reg(16'h8400 + 8*n, 16'h1110 + n*16'h1000);
            rd_reg(16'h8402 + 8*n, 16'h0220 + n);
            rd_reg(16'h8404 + 8*n, (n[0] ? 16'h8001 : 16'h0006));
        end

        // Byte Enables
        for (n = 0; n < 4; n = n + 1) begin
            wr_reg (16'h8400 + 8*n, 16'h1234);
            wr_byte(16'h8400 + 8*n, 8'hAB);          // low byte, bit 0 stays 0
            rd_reg (16'h8400 + 8*n, 16'h12AA);
            wr_byte(16'h8401 + 8*n, 8'hCD);          // high byte
            rd_reg (16'h8400 + 8*n, 16'hCDAA);
            wr_reg (16'h8402 + 8*n, 16'h1234);
            wr_byte(16'h8402 + 8*n, 8'h77);
            rd_reg (16'h8402 + 8*n, 16'h1277);
            wr_byte(16'h8403 + 8*n, 8'h31);
            rd_reg (16'h8402 + 8*n, 16'h3177);
            wr_reg (16'h8404 + 8*n, 16'h0000);
            wr_byte(16'h8404 + 8*n, 8'hFF);          // only R W X
            rd_reg (16'h8404 + 8*n, 16'h0007);
            wr_byte(16'h8405 + 8*n, 8'hFF);          // only V
            rd_reg (16'h8404 + 8*n, 16'h8007);
            wr_byte(16'h8404 + 8*n, 8'h00);
            rd_reg (16'h8404 + 8*n, 16'h8000);
        end
        wr_byte(A_CTRL, 8'h01);
        rd_reg (A_CTRL, 16'h0001);
        wr_byte(16'h8421, 8'h00);                    // high byte has no bits
        rd_reg (A_CTRL, 16'h0001);
        wr_byte(A_CTRL, 8'h00); 

        // read-only registers ignore writes
        wr_reg(A_FADDR, 16'hFFFF);
        wr_reg(A_FINFO, 16'hFFFF);
        check_fault_regs(16'h0000, 16'h0000);
        load(`PRIV_U, 16'h8402, 1'b1, 16'h0000);      // make them non zero
        wr_reg(A_FADDR, 16'h0000);
        wr_reg(A_FINFO, 16'h0000);
        check_fault_regs(16'h8402, 16'h0802);

        // unused addresses read 0 and writes change nothing
        wr_reg(16'h8406, 16'hFFFF);
        wr_reg(16'h8426, 16'hFFFF);
        wr_reg(16'h8440, 16'hFFFF);
        wr_reg(16'h84FE, 16'hFFFF);
        rd_reg(16'h8406, 16'h0000);
        rd_reg(16'h8426, 16'h0000);
        rd_reg(16'h8440, 16'h0000);
        rd_reg(16'h84FE, 16'h0000);
        rd_reg(16'h8400, 16'hCDAA);
        rd_reg(16'h8404, 16'h8000);
        rd_reg(A_CTRL,   16'h0000);

        // reset clears everything again
        do_reset;
        for (i = 16'h8400; i <= 16'h8424; i = i + 2)
            rd_reg(i[15:0], 16'h0000);

        // T2
        $display("T16-2 : M-mode identity mapping, no faults");
        do_reset;
        for (k = 0; k < 2; k = k + 1) begin
            for (n = 0; n < 4; n = n + 1)
                set_seg(n, 16'h2000, (k ? 16'h0004 : 16'h0000), (k ? P_V : 16'h0000));
            wr_reg(A_CTRL, 16'h0001);
            load (`PRIV_M, 16'h0000, 0, 16'h0000);
            store(`PRIV_M, 16'h0102, 16'h5A5A, 0, 16'h0102);
            load (`PRIV_M, 16'h0102, 0, 16'h0102);
            load (`PRIV_M, 16'h3FFE, 0, 16'h3FFE);
            store(`PRIV_M, 16'h4000, 16'h1111, 0, 16'h4000);
            load (`PRIV_M, 16'h7FFE, 0, 16'h7FFE);
            store(`PRIV_M, 16'h8000, 16'h00FF, 0, 16'h8000);
            load (`PRIV_M, 16'h8400, 0, 16'h8400);
            load (`PRIV_M, 16'hC000, 0, 16'hC000);
            store(`PRIV_M, 16'hFFFE, 16'h2222, 0, 16'hFFFE);
            fetch(`PRIV_M, 16'h0000, 0);
            fetch(`PRIV_M, 16'h3FFC, 0);
            fetch(`PRIV_M, 16'hFFFC, 0);
        end
        check_fault_regs(16'h0000, 16'h0000);        // nothing was captured

        // T3
        $display("T16-3 : U-mode with EN=0, identity mapping, 0x84xx faults");
        do_reset;
        for (n = 0; n < 4; n = n + 1)
            set_seg(n, 16'h2000, 16'h0000, 16'h0000);
        load (`PRIV_U, 16'h0000, 0, 16'h0000);
        store(`PRIV_U, 16'h1234, 16'hBEEF, 0, 16'h1234);
        load (`PRIV_U, 16'h1234, 0, 16'h1234);
        load (`PRIV_U, 16'h7FFE, 0, 16'h7FFE);
        store(`PRIV_U, 16'h8000, 16'h0001, 0, 16'h8000);
        load (`PRIV_U, 16'h83FE, 0, 16'h83FE);
        load (`PRIV_U, 16'h8500, 0, 16'h8500);               // unmapped: bus_err
        load (`PRIV_U, 16'hC000, 0, 16'hC000); 
        fetch(`PRIV_U, 16'h0000, 0);
        fetch(`PRIV_U, 16'h3FFC, 0);
        load (`PRIV_U, 16'h8400, 1, 16'h0000);
        check_fault_regs(16'h8400, 16'h0802);
        store(`PRIV_U, 16'h8420, 16'h0001, 1, 16'h0000);
        check_fault_regs(16'h8420, 16'h0812);
        rd_reg(A_CTRL, 16'h0000);                           // blocked store did nothing
        access(`PRIV_U, 1'b0, 16'h84FF, 16'h0000, 2'b10, 1, 16'h0000);
        check_fault_regs(16'h84FF, 16'h0802);

        // T4
        $display("T16-4 : translation in 4 segments, offsets 0, LIMIT-1, LIMIT");
        do_reset;
        for (n = 0; n < 4; n = n + 1)
            set_seg(n, 16'h1000 + n*16'h1800,
                    (n == 0) ? 16'h0100 : (n == 1) ? 16'h0002 :
                    (n == 2) ? 16'h1000 : 16'h3FFE,
                    P_V | P_R | P_W | P_X);
        wr_reg(A_CTRL, 16'h0001);
        for (n = 0; n < 4; n = n + 1) begin
            base = 16'h1000 + n*16'h1800;
            lim  = (n == 0) ? 16'h0100 : (n == 1) ? 16'h0002 :
                   (n == 2) ? 16'h1000 : 16'h3FFE;
            // offset 0
            load (`PRIV_U, {n[1:0], 14'd0}, 0, base);
            store(`PRIV_U, {n[1:0], 14'd0}, 16'h7000 + n, 0, base);
            load (`PRIV_U, {n[1:0], 14'd0}, 0, base); 

            // offset LIMIT-1 (last byte, odd address)
            access(`PRIV_U, 1'b0, {n[1:0], 14'd0} + lim - 16'd1, 16'h0000, 2'b10,
                   0, base + lim - 16'd1);
            access(`PRIV_U, 1'b1, {n[1:0], 14'd0} + lim - 16'd1, 16'h9999, 2'b10,
                   0, base + lim - 16'd1);

            // offset LIMIT
            load (`PRIV_U, {n[1:0], 14'd0} + lim, 1, 16'h0000);
            check_fault_regs({n[1:0], 14'd0} + lim, 16'h0100 | n[15:0]);
            store(`PRIV_U, {n[1:0], 14'd0} + lim, 16'h1234, 1, 16'h0000);
            check_fault_regs({n[1:0], 14'd0} + lim, 16'h0110 | n[15:0]);
        end

        // LIMIT = 0 blocks the whole segment
        wr_reg(16'h8402, 16'h0000);
        exp_data_test_ff = 1'b1;          // so the fetch at pc 0 faults too
        load(`PRIV_U, 16'h0000, 1, 16'h0000);
        exp_data_test_ff = 1'b0;

        // LIMIT = 0x4000 and values above it allow the whole segment
        wr_reg(16'h8402, 16'h4000);
        load(`PRIV_U, 16'h3FFE, 0, 16'h4FFE);
        wr_reg(16'h8402, 16'hFFFF);
        rd_reg(16'h8402, 16'hFFFF);
        load(`PRIV_U, 16'h3FFE, 0, 16'h4FFE);

        // BASE + offset wraps around at 0xFFFF
        wr_reg(16'h8400, 16'hFFF0);
        load(`PRIV_U, 16'h0020, 0, 16'h0010);

        // translated address in the unmapped area gives bus_err
        wr_reg(16'h8400, 16'h9000);
        load(`PRIV_U, 16'h0004, 0, 16'h9004);

        // T5
        $display("T16-5 : permission matrix and V=0");
        do_reset;
        wr_reg(A_CTRL, 16'h0001);
        exp_data_test_ff = 1'b1;            // segment 0 has no X permission here
        for (n = 0; n < 4; n = n + 1) begin
            for (p = 0; p < 4; p = p + 1) begin    
                set_seg(n, 16'h2000, 16'h0100, P_V | p[15:0]);
                // load
                if (p[0]) load(`PRIV_U, {n[1:0], 14'h0010}, 0, 16'h2010);
                else begin
                    load(`PRIV_U, {n[1:0], 14'h0010}, 1, 16'h0000);
                    check_fault_regs({n[1:0], 14'h0010}, 16'h0200 | n[15:0]);
                end
                // store
                if (p[1]) store(`PRIV_U, {n[1:0], 14'h0010}, 16'h4321, 0, 16'h2010);
                else begin
                    store(`PRIV_U, {n[1:0], 14'h0010}, 16'h4321, 1, 16'h0000);
                    check_fault_regs({n[1:0], 14'h0010}, 16'h0210 | n[15:0]);
                end
            end

            // V = 0 faults even with all permissions
            set_seg(n, 16'h2000, 16'h0100, P_R | P_W | P_X);
            load (`PRIV_U, {n[1:0], 14'h0010}, 1, 16'h0000);
            check_fault_regs({n[1:0], 14'h0010}, 16'h0400 | n[15:0]);
            store(`PRIV_U, {n[1:0], 14'h0010}, 16'h4321, 1, 16'h0000);
            check_fault_regs({n[1:0], 14'h0010}, 16'h0410 | n[15:0]);

            // only the first failed check is reported: V=0 before limit
            load (`PRIV_U, {n[1:0], 14'h0200}, 1, 16'h0000);
            check_fault_regs({n[1:0], 14'h0200}, 16'h0400 | n[15:0]);

            // limit before permission
            set_seg(n, 16'h2000, 16'h0100, P_V);
            load (`PRIV_U, {n[1:0], 14'h0200}, 1, 16'h0000);
            check_fault_regs({n[1:0], 14'h0200}, 16'h0100 | n[15:0]);
        end
        exp_data_test_ff = 1'b0;

        // T6
        $display("T16-6 : segment mapped onto 0x8400, U-mode faults");
        do_reset;
        set_seg(0, 16'h0000, 16'h4000, P_V | P_R | P_X);
        set_seg(2, 16'h8400, 16'h0100, P_V | P_R | P_W);
        wr_reg(A_CTRL, 16'h0001);
        load (`PRIV_U, 16'h8000, 1, 16'h0000);
        check_fault_regs(16'h8000, 16'h0802);
        store(`PRIV_U, 16'h8020, 16'h0000, 1, 16'h0000);
        check_fault_regs(16'h8020, 16'h0812);
        rd_reg(A_CTRL, 16'h0001);                    // MMU still enabled
        access(`PRIV_U, 1'b1, 16'h80FF, 16'h0000, 2'b10, 1, 16'h0000);
        check_fault_regs(16'h80FF, 16'h0812);

        // M-mode is not translated and not blocked
        load (`PRIV_M, 16'h8420, 0, 16'h8420);

        // boundary below: 0x83FE allowed, 0x8400 blocked
        set_seg(1, 16'h83F0, 16'h0100, P_V | P_R | P_W);
        load (`PRIV_U, 16'h400E, 0, 16'h83FE);
        load (`PRIV_U, 16'h4010, 1, 16'h0000);
        check_fault_regs(16'h4010, 16'h0801);

        // boundary above: 0x84FE blocked, 0x8500 is not an MMU register
        set_seg(3, 16'h84F0, 16'h0100, P_V | P_R | P_W);
        load (`PRIV_U, 16'hC00E, 1, 16'h0000);
        load (`PRIV_U, 16'hC010, 0, 16'h8500);

        // a normal segment fault is reported instead of the register fault
        set_seg(2, 16'h8400, 16'h0100, P_V);
        load (`PRIV_U, 16'h8000, 1, 16'h0000);
        check_fault_regs(16'h8000, 16'h0202);

        // T7
        $display("T16-7 : fetch check");
        do_reset;

        // MMU disabled: no fetch fault
        fetch(`PRIV_U, 16'h0000, 0);
        wr_reg(A_CTRL, 16'h0001);
        for (n = 0; n < 4; n = n + 1) begin
            // V = 0
            set_seg(n, 16'h0000, 16'h0100, P_R | P_W | P_X);
            fetch(`PRIV_U, {n[1:0], 14'h0000}, 1);
            check_fault_regs({n[1:0], 14'h0000}, 16'h0420 | n[15:0]);

            // X missing
            set_seg(n, 16'h0000, 16'h0100, P_V | P_R | P_W);
            fetch(`PRIV_U, {n[1:0], 14'h0004}, 1);
            check_fault_regs({n[1:0], 14'h0004}, 16'h0220 | n[15:0]);

            // X present: inside and outside the limit
            set_seg(n, 16'h2000, 16'h0100, P_V | P_X);
            fetch(`PRIV_U, {n[1:0], 14'h0000}, 0);
            fetch(`PRIV_U, {n[1:0], 14'h00FC}, 0);
            fetch(`PRIV_U, {n[1:0], 14'h00FF}, 0);
            fetch(`PRIV_U, {n[1:0], 14'h0100}, 1);
            check_fault_regs({n[1:0], 14'h0100}, 16'h0120 | n[15:0]);
            fetch(`PRIV_U, {n[1:0], 14'h3FFC}, 1);
            check_fault_regs({n[1:0], 14'h3FFC}, 16'h0120 | n[15:0]);

            // M-mode never faults
            fetch(`PRIV_M, {n[1:0], 14'h0100}, 0);
            set_seg(n, 16'h0000, 16'h0000, 16'h0000);
            fetch(`PRIV_M, {n[1:0], 14'h0000}, 0);
        end

        // PC walking on after a fetch fault keeps the first address
        set_seg(0, 16'h0000, 16'h0100, P_V | P_X);
        @(posedge clk); #1; priv = `PRIV_U; fetch_pc = 16'h00FC;
        #8 check_idle(1'b0);
        for (i = 0; i < 4; i = i + 1) begin
            @(posedge clk); #1; fetch_pc = 16'h0100 + 4*i;
            #8 check_idle(1'b1);
        end

        @(posedge clk); #1;               // PC held (pipeline stall)
        #8 check_idle(1'b1);
        @(posedge clk); #1; priv = `PRIV_M;
        check_fault_regs(16'h0100, 16'h0120);

        // a jump to another faulting address is a new fault
        @(posedge clk); #1; priv = `PRIV_U; fetch_pc = 16'h0200;
        @(posedge clk); #1; fetch_pc = 16'h0800;
        #8 check_idle(1'b1);
        @(posedge clk); #1; priv = `PRIV_M;
        check_fault_regs(16'h0800, 16'h0120);

        // T8
        $display("T16-8 : fault response, capture registers, bus_err");
        do_reset;
        set_seg(0, 16'h0000, 16'h4000, P_V | P_X);
        set_seg(1, 16'h4000, 16'h0100, P_V | P_R);
        set_seg(3, 16'h9000, 16'h0100, P_V | P_R | P_W);
        wr_reg(A_CTRL, 16'h0001);
        wait_states = 5;                  // a fault must not wait for the bus
        @(posedge clk); #1;
        priv = `PRIV_U; c_req = 1; c_we = 1; c_addr = 16'h4004; c_wdata = 16'hDEAD; c_be = 2'b11;
        #8;
        check("m_req",   m_req,   0);     // same cycle, before any clock edge
        check("c_ready", c_ready, 1);
        check("fault",   fault,   1);
        check_active(1'b1, 16'h0000);
        @(posedge clk); #1;
        c_req = 0; c_we = 0; priv = `PRIV_M;
        #8 check_idle(1'b0);
        check("ram unchanged", ram[14'h2002], 16'h2002 ^ 16'hA5A5);
        check_fault_regs(16'h4004, 16'h0211);

        // an allowed access keeps the old fault information
        load(`PRIV_U, 16'h4004, 0, 16'h4004);
        check_fault_regs(16'h4004, 16'h0211);
        // the next fault replaces it
        load(`PRIV_U, 16'h8004, 1, 16'h0000);
        check_fault_regs(16'h8004, 16'h0402);

        // if data fault and fetch fault occur together: the data fault is saved
        set_seg(2, 16'h0000, 16'h0000, 16'h0000);
        @(posedge clk); #1;
        priv = `PRIV_U; fetch_pc = 16'h8000;
        c_req = 1; c_we = 0; c_addr = 16'h4200; c_be = 2'b11; c_wdata = 0;
        #8;
        check_active(1'b1, 16'h0000);
        check("fetch_fault", fetch_fault, 1);
        @(posedge clk); #1;
        c_req = 0;                        // fetch still faulting at same pc
        @(posedge clk); #1;
        priv = `PRIV_M; fetch_pc = 0;
        check_fault_regs(16'h4200, 16'h0101);

        // bus_err follows m_err
        wait_states = 1;
        load (`PRIV_U, 16'hC000, 0, 16'h9000);           // translated to unmapped
        load (`PRIV_M, 16'h8500, 0, 16'h8500);
        store(`PRIV_M, 16'hFFFE, 16'h0000, 0, 16'hFFFE);
        load (`PRIV_M, 16'h0000, 0, 16'h0000);         // bus_err back to 0
        check_fault_regs(16'h4200, 16'h0101);        // bus_err is not a MMU fault
        wait_states = 0;

        // an error from the bus without a request must be ignored
        // (checked while reset is active)
        @(posedge clk); #1;
        rst = 1'b1;
        force m_err = 1'b1;
        #8 check("bus_err", bus_err, 0);
        release m_err;
        #1 m_err = 1'b0;
        @(posedge clk); #1;
        rst = 1'b0; exp_en = 1'b0;

        
        
        repeat (3) @(posedge clk);
        if (errors == 0) $display("PASS");
        else             $display("FAIL: %0d errors", errors);
        $finish(0);
    end

endmodule
`default_nettype wire
