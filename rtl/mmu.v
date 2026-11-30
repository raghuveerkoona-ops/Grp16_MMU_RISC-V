// mmu.v  (Group 16 : Memory Management Unit (Base-and-bound segmentation MMU))
`default_nettype none

`include "rv16_defs.vh"

module mmu (
    input  wire        clk, rst,
    input  wire [1:0]  priv,

    // Fetch check
    input  wire [15:0] fetch_pc,
    output reg         fetch_fault,

    // Core side (from lsu)
    input  wire        c_req, c_we,
    input  wire [15:0] c_addr, c_wdata,
    input  wire [1:0]  c_be,
    output wire [15:0] c_rdata,
    output wire        c_ready,
    output reg         fault,
    output wire        bus_err,

    // Bus side (to bus)
    output wire        m_req, m_we,
    output reg  [15:0] m_addr,
    output wire [15:0] m_wdata,
    output wire [1:0]  m_be,
    input  wire [15:0] m_rdata,
    input  wire        m_ready, m_err,

    // Register slave port (slave 5)
    input  wire        s_req, s_we,
    input  wire [15:0] s_addr, s_wdata,
    input  wire [1:0]  s_be,
    output reg  [15:0] s_rdata,
    output wire        s_ready,
    output wire        mmu_en
);

    // Upper byte of the MMU register addresses (0x84xx)
    localparam [7:0] MMU_PAGE = 8'h84;

    // Register offsets inside one segment (s_addr[2:1])
    localparam [1:0] REG_BASE  = 2'd0;   // 8400 + 8n
    localparam [1:0] REG_LIMIT = 2'd1;   // 8402 + 8n
    localparam [1:0] REG_PERM  = 2'd2;   // 8404 + 8n

    // Word numbers of the other registers (s_addr[7:1])
    localparam [6:0] REG_CTRL  = 7'h10;  // 8420
    localparam [6:0] REG_FADDR = 7'h11;  // 8422
    localparam [6:0] REG_FINFO = 7'h12;  // 8424

    // Bit positions in SEGn_PERM
    localparam PERM_R = 0;
    localparam PERM_W = 1;
    localparam PERM_X = 2;
    localparam PERM_V = 15;


    // Registers
    reg [15:0] seg_base  [0:3];
    reg [15:0] seg_limit [0:3];
    reg [15:0] seg_perm  [0:3];
    reg        en;
    reg [15:0] faddr, finfo;

    // To remember the previous fetch fault (see fault capture below)
    reg        old_fetch_fault;
    reg [15:0] old_fetch_pc;

    assign mmu_en  = en;
    assign s_ready = s_req;              // zero wait states


    // data access

    wire [1:0]  d_seg    = c_addr[15:14];
    wire [13:0] d_off    = c_addr[13:0];
    wire [15:0] d_base   = seg_base[d_seg];
    wire [15:0] d_limit  = seg_limit[d_seg];
    wire [15:0] d_perm   = seg_perm[d_seg];

    wire user_mode  = (priv == `PRIV_U);
    wire translate  = user_mode & en;


    wire d_over_limit = ({2'b00, d_off} >= d_limit);
    wire d_no_perm    = c_we ? ~d_perm[PERM_W] : ~d_perm[PERM_R];

    // Reason bits of a data fault (only one of them is set)
    reg f_invalid, f_limit, f_perm, f_mmureg;

    always @(*) begin
        // defaults
        m_addr    = c_addr;
        f_invalid = 1'b0;
        f_limit   = 1'b0;
        f_perm    = 1'b0;
        f_mmureg  = 1'b0;

        // Translation and Segment checks
        if (translate) begin
            m_addr = d_base + {2'b00, d_off};     // wraps around at 0xFFFF
            if (c_req) begin
                if (!d_perm[PERM_V])
                    f_invalid = 1'b1;
                else if (d_over_limit)
                    f_limit = 1'b1;
                else if (d_no_perm)
                    f_perm = 1'b1;
            end
        end

        // U-mode may never touch the MMU registers (physical address check)
        if (c_req && user_mode && !(f_invalid || f_limit || f_perm)) begin
            if (m_addr[15:8] == MMU_PAGE)
                f_mmureg = 1'b1;
        end
        fault = f_invalid | f_limit | f_perm | f_mmureg;
    end


    // core side and bus side connections

    assign m_req   = c_req & ~fault;       //  Blocked access never reaches the bus
    assign m_we    = c_we;
    assign m_wdata = c_wdata;
    assign m_be    = c_be;

    assign c_rdata = m_rdata;
    assign c_ready = fault ? 1'b1 : m_ready;    
    assign bus_err = c_req & m_err;


    // instruction fetch check (no translation)

    wire [1:0]  i_seg   = fetch_pc[15:14];
    wire [15:0] i_limit = seg_limit[i_seg];
    wire [15:0] i_perm  = seg_perm[i_seg];
    wire        i_over_limit = ({2'b00, fetch_pc[13:0]} >= i_limit);

    
    // Reason bits of a fetch fault (only one of them is set)
    reg i_f_invalid, i_f_limit, i_f_perm;

    always @(*) begin
        i_f_invalid = 1'b0;
        i_f_limit   = 1'b0;
        i_f_perm    = 1'b0;

        if (translate) begin
            if (!i_perm[PERM_V])
                i_f_invalid = 1'b1;
            else if (i_over_limit)
                i_f_limit = 1'b1;
            else if (!i_perm[PERM_X])
                i_f_perm = 1'b1;
        end

        fetch_fault = i_f_invalid | i_f_limit | i_f_perm;
    end


    // Fault Information Words (format of MMU_FINFO)
    // bit:  11      10    9     8      5      4     1:0
    //       mmureg  V=0   perm  limit  fetch  store segment

    wire [15:0] data_info  = {4'b0000, f_mmureg, f_invalid, f_perm, f_limit,
                              2'b00, 1'b0, c_we, 2'b00, d_seg};
    wire [15:0] fetch_info = {4'b0000, 1'b0, i_f_invalid, i_f_perm, i_f_limit,
                              2'b00, 1'b1, 1'b0, 2'b00, i_seg};

    wire same_fetch_fault = old_fetch_fault &  
                            ((fetch_pc == old_fetch_pc) |
                             (fetch_pc == old_fetch_pc + 16'd4));
    wire new_fetch_fault  = fetch_fault & ~same_fetch_fault;

    
    // Fault Capture (a data fault has priority, as it is the older instruction)

    always @(posedge clk) begin
        if (rst) begin
            faddr           <= 16'd0;
            finfo           <= 16'd0;
            old_fetch_fault <= 1'b0;
            old_fetch_pc    <= 16'd0;
        end else begin
            old_fetch_fault <= fetch_fault;
            old_fetch_pc    <= fetch_pc;
            if (fault) begin
                faddr <= c_addr;
                finfo <= data_info;
            end else if (new_fetch_fault) begin
                faddr <= fetch_pc;
                finfo <= fetch_info;
            end
        end
    end

    
    // Register Writes (with byte enables)
    
    wire       reg_write = s_req & s_we;
    wire [6:0] reg_word  = s_addr[7:1];
    wire       seg_area  = (s_addr[7:5] == 3'b000);   // 8400 - 841F
    wire [1:0] reg_seg   = s_addr[4:3];
    wire [1:0] reg_sel   = s_addr[2:1];

    always @(posedge clk) begin
        if (rst) begin
            seg_base[0]  <= 16'd0;  seg_base[1]  <= 16'd0;
            seg_base[2]  <= 16'd0;  seg_base[3]  <= 16'd0;
            seg_limit[0] <= 16'd0;  seg_limit[1] <= 16'd0;
            seg_limit[2] <= 16'd0;  seg_limit[3] <= 16'd0;
            seg_perm[0]  <= 16'd0;  seg_perm[1]  <= 16'd0;
            seg_perm[2]  <= 16'd0;  seg_perm[3]  <= 16'd0;
            en           <= 1'b0;
        end else if (reg_write) begin
            if (seg_area) begin
                case (reg_sel)
                    REG_BASE: begin
                        // bit 0 always stays 0
                        if (s_be[0]) seg_base[reg_seg][7:0]  <= {s_wdata[7:1], 1'b0};
                        if (s_be[1]) seg_base[reg_seg][15:8] <= s_wdata[15:8];
                    end
                    REG_LIMIT: begin
                        if (s_be[0]) seg_limit[reg_seg][7:0]  <= s_wdata[7:0];
                        if (s_be[1]) seg_limit[reg_seg][15:8] <= s_wdata[15:8];
                    end
                    REG_PERM: begin
                        // only R, W, X (low byte) and V (high byte) exist
                        if (s_be[0]) seg_perm[reg_seg][7:0]  <= {5'b00000, s_wdata[2:0]};
                        if (s_be[1]) seg_perm[reg_seg][15:8] <= {s_wdata[15], 7'b0000000};
                    end
                    default: begin
                                      // 8406 + 8n : no register here, write is ignored
                    end
                endcase
            end else if (reg_word == REG_CTRL) begin
                if (s_be[0]) en <= s_wdata[0];
            end
        end
    end

    
    // Register Reads 
    
    wire [15:0] rd_base  = seg_base[reg_seg];
    wire [15:0] rd_limit = seg_limit[reg_seg];
    wire [15:0] rd_perm  = seg_perm[reg_seg];

    always @(*) begin
        s_rdata = 16'd0;                
        if (seg_area) begin
            case (reg_sel)
                REG_BASE:  s_rdata = rd_base;
                REG_LIMIT: s_rdata = rd_limit;
                REG_PERM:  s_rdata = rd_perm;
                default:   s_rdata = 16'd0;
            endcase
        end else begin
            case (reg_word)
                REG_CTRL:  s_rdata = {15'd0, en};
                REG_FADDR: s_rdata = faddr;
                REG_FINFO: s_rdata = finfo;
                default:   s_rdata = 16'd0;
            endcase
        end
    end

    wire unused_bits = &{1'b0, s_addr[15:8], s_addr[0]};
    // This wire only tells the lint tool that leaving them unused is intentional.

endmodule
`default_nettype wire
