`default_nettype none

// One set's tree PLRU state. The cache supplies its valid bits separately;
// invalid ways always take priority over the tree, lowest way first.
module plru #(
    parameter NUM_WAYS = 4,
    parameter WAY_BITS = $clog2((NUM_WAYS > 1) ? NUM_WAYS : 2)
) (
    input  wire                i_clk,
    input  wire                i_rst,
    input  wire [NUM_WAYS-1:0]  i_valid,
    input  wire                i_touch,
    input  wire [WAY_BITS-1:0]  i_touch_way,
    output wire [WAY_BITS-1:0]  o_victim_way
);
    localparam TREE_BITS = NUM_WAYS > 1 ? (1 << $clog2(NUM_WAYS)) - 1 : 1;
    reg [TREE_BITS-1:0] tree;
    wire [TREE_BITS-1:0] next_tree;
    plru_tree #(.NUM_WAYS(NUM_WAYS), .WAY_BITS(WAY_BITS)) policy (
        .i_valid(i_valid), .i_touch_way(i_touch_way), .i_tree(tree),
        .o_tree(next_tree), .o_victim_way(o_victim_way)
    );
    always @(posedge i_clk) begin
        if (i_rst) tree <= {TREE_BITS{1'b0}};
        else if (i_touch) tree <= next_tree;
    end
endmodule

`default_nettype wire
