// Testbench storage with the same read, reset and write timing as the
// course's generated sram_decl.vh. The design only sees the flat ports.
`ifndef PHASE8_SRAM_MODEL_VH
`define PHASE8_SRAM_MODEL_VH

module sram_model #(parameter ENTRIES=1, WIDTH=1,
                    ADDR_W=ENTRIES > 1 ? $clog2(ENTRIES) : 1) (
    input wire clk, rst, we,
    input wire [ADDR_W-1:0] waddr,
    input wire [WIDTH-1:0] wdata,
    output wire [ENTRIES*WIDTH-1:0] contents
);
    reg [WIDTH-1:0] mem [0:ENTRIES-1];
    reg we_q;
    reg [ADDR_W-1:0] addr_q;
    reg [WIDTH-1:0] data_q;
    integer i;
    genvar k;
    generate
        for (k=0; k<ENTRIES; k=k+1) begin : entry
            assign contents[k*WIDTH +: WIDTH] = mem[k];
        end
    endgenerate
    initial for (i=0; i<ENTRIES; i=i+1) mem[i] = 0;

    always @(negedge clk) begin
        #1;
        we_q   <= (we === 1'b1);
        addr_q <= waddr;
        data_q <= wdata;
    end

    always @(posedge clk) begin
        if (rst)
            for (i=0; i<ENTRIES; i=i+1) mem[i] <= 0;
        else if (we_q) begin
            if ((^addr_q === 1'bx) || addr_q >= ENTRIES)
                $fatal(1, "%m: invalid write address %h for %0d entries", addr_q, ENTRIES);
            mem[addr_q] <= data_q;
        end
    end
endmodule

`define SRAM_BANK(name, entries, width) \
    wire [(entries)*(width)-1:0] name; \
    wire name``_we; \
    wire [((entries)>1 ? $clog2(entries) : 1)-1:0] name``_waddr; \
    wire [(width)-1:0] name``_wdata; \
    sram_model #(.ENTRIES(entries), .WIDTH(width)) name``_mem \
        (clk, rst, name``_we, name``_waddr, name``_wdata, name);

`define CACHE_STORAGE(kb, ways, bytes, policy) \
    localparam TB_SETS = (kb)*1024/((bytes)*(ways)); \
    localparam TB_LINES = TB_SETS << $clog2(ways); \
    localparam TB_LINE_W = 8*(bytes) + 2 + 32 - $clog2(bytes) - $clog2(TB_SETS); \
    localparam TB_REPL_W = (ways)==1 ? 1 : (policy)==1 ? \
        (1 << $clog2(ways))-1 : (ways)*$clog2(ways); \
    `SRAM_BANK(line, TB_LINES, TB_LINE_W) \
    `SRAM_BANK(repl, TB_SETS, TB_REPL_W) \
    `SRAM_BANK(store, 64, 57)

`define SRAM_PORTS(name) \
    .i_sram_``name(name), .o_sram_``name``_we(name``_we), \
    .o_sram_``name``_waddr(name``_waddr), .o_sram_``name``_wdata(name``_wdata)
`define CACHE_STORAGE_PORTS `SRAM_PORTS(line), `SRAM_PORTS(repl), `SRAM_PORTS(store)

`endif
