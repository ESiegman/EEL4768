`default_nettype none

// Set-associative data cache used by the hart's load-store unit.
module cache #(
    // Replacement policy: 0 = LRU, 1 = PLRU.
    parameter EVICT_POLICY = 0,
    // Lines per set: 1 = direct mapped, the number of lines = fully
    // associative.
    parameter NUM_WAYS     = 1,
    // Data capacity in KB. Tags, valid bits and dirty bits are not counted.
    parameter CACHE_SIZE   = 16,
    // Bytes per line.
    parameter BLOCK_SIZE   = 128,
    // Next-line prefetch on a load miss: 1 = on, 0 = off.
    parameter PREFETCH_EN  = 0,
    // The hart adds a buffer of committed store words alongside its L1.
    parameter FORWARD_STORES = 0,
    parameter LOAD_LOOKAHEAD = 0,
    // External storage geometry, derived from the cache configuration.
    parameter SRAM_SETS = CACHE_SIZE * 1024 / (BLOCK_SIZE * NUM_WAYS),
    parameter SRAM_WAY_BITS = $clog2(NUM_WAYS),
    parameter SRAM_WAY_SLOTS = 1 << SRAM_WAY_BITS,
    parameter SRAM_LINES = SRAM_SETS * SRAM_WAY_SLOTS,
    parameter SRAM_LINE_W = BLOCK_SIZE * 8 + 2 + 32 - $clog2(BLOCK_SIZE) - $clog2(SRAM_SETS),
    parameter SRAM_REPL_W = NUM_WAYS == 1 ? 1 : EVICT_POLICY == 1 ?
                            SRAM_WAY_SLOTS - 1 : NUM_WAYS * SRAM_WAY_BITS,
    parameter SRAM_SET_AW = SRAM_SETS > 1 ? $clog2(SRAM_SETS) : 1,
    parameter SRAM_LINE_AW = SRAM_LINES > 1 ? $clog2(SRAM_LINES) : 1
) (
    // All entries are visible for combinational reads. One entry per bank
    // can be written on the rising edge.
    input  wire [SRAM_LINES*SRAM_LINE_W-1:0] i_sram_line,
    output wire                     o_sram_line_we,
    output wire [SRAM_LINE_AW-1:0]  o_sram_line_waddr,
    output wire [SRAM_LINE_W-1:0]   o_sram_line_wdata,
    input  wire [SRAM_SETS*SRAM_REPL_W-1:0] i_sram_repl,
    output wire                     o_sram_repl_we,
    output wire [SRAM_SET_AW-1:0]   o_sram_repl_waddr,
    output wire [SRAM_REPL_W-1:0]   o_sram_repl_wdata,
    input  wire [64*57-1:0]         i_sram_store,
    output wire                     o_sram_store_we,
    output wire [5:0]               o_sram_store_waddr,
    output wire [56:0]              o_sram_store_wdata,

    // Global clock.
    input  wire                    i_clk,
    // Synchronous active-high reset.
    input  wire                    i_rst,
    // CPU side: the phase 4 data memory port, plus `o_ready` to stall the
    // pipeline while the cache waits on main memory. How the cache tells the
    // pipeline to stall is up to you, so you can change these ports.
    input  wire                    i_ren,
    input  wire                    i_wen,
    input  wire [31:0]             i_addr,
    input  wire [ 3:0]             i_mask,
    input  wire [31:0]             i_wdata,
    output wire                    o_ready,
    output wire [31:0]             o_rdata,
    // Memory side: one whole line (BLOCK_SIZE bytes) per transfer.
    //
    // Line read request, high for one cycle per request.
    output wire                    o_mem_rd,
    // Line-aligned address of the line to read.
    output wire [31:0]             o_mem_rd_addr,
    // High for one cycle when a requested line arrives. Memory answers
    // requests in order, after a delay set by the testbench: wait for this
    // signal instead of counting cycles.
    input  wire                    i_mem_valid,
    // The whole line, valid while `i_mem_valid` is high.
    input  wire [BLOCK_SIZE*8-1:0] i_mem_rd_data,
    // Line write, high for one cycle per write. Memory applies it on that
    // clock edge.
    output wire                    o_mem_wr,
    // Line-aligned address of the write.
    output wire [31:0]             o_mem_wr_addr,
    // Write data, in place within the line.
    output wire [BLOCK_SIZE*8-1:0] o_mem_wr_data,
    // One bit per byte: all ones for a dirty write-back, only the stored
    // bytes for a write-through.
    output wire [BLOCK_SIZE-1:0]   o_mem_wr_be,
    // Optional line lookup for an aligned load the LSU has already admitted.
    input  wire                    i_hint_valid,
    input  wire [31:0]             i_hint_addr
);

    localparam OFFSET_BITS = $clog2(BLOCK_SIZE);
    localparam NUM_SETS = SRAM_SETS;
    localparam SET_BITS = $clog2((NUM_SETS > 1) ? NUM_SETS : 2);
    localparam WAY_BITS = $clog2((NUM_WAYS > 1) ? NUM_WAYS : 2);
    localparam [31:0] BLOCK_BYTES = BLOCK_SIZE;

    // Four in-flight records track the in-order memory replies. A demand
    // reserves another slot for its next-line request, so that prefetch can
    // always issue in the following cycle, even at arbitrary memory latency.
    localparam REQUEST_DEPTH = 4;
    localparam [2:0] REQUEST_LIMIT = REQUEST_DEPTH;
    localparam [2:0] DEMAND_LIMIT = REQUEST_DEPTH-1;
    reg [1:0] request_head;
    reg [1:0] request_tail;
    reg [2:0] request_count;
    wire [REQUEST_DEPTH-1:0] request_prefetch;
    wire [31:0] request_addr [0:REQUEST_DEPTH-1];
    reg prefetch_pending;
    reg [31:0] pending_addr;

    wire [31:0] demand_line_addr = {i_addr[31:OFFSET_BITS], {OFFSET_BITS{1'b0}}};
    wire [31:0] hint_line_addr = {i_hint_addr[31:OFFSET_BITS], {OFFSET_BITS{1'b0}}};
    wire [31:0] prefetch_lookup_addr = prefetch_pending ? pending_addr : hint_line_addr;
    wire [REQUEST_DEPTH:0] demand_duplicate;
    wire [REQUEST_DEPTH:0] prefetch_duplicate;
    assign demand_duplicate[0] = 1'b0;
    assign prefetch_duplicate[0] = 1'b0;

    wire request_pop = ~i_rst & i_mem_valid & (request_count != 0);
    wire demand_return = request_pop & ~request_prefetch[request_head];
    wire prefetch_return = request_pop & request_prefetch[request_head];
    wire [NUM_WAYS-1:0] prefetch_cached_vec;
    wire [NUM_WAYS-1:0] fill_cached_vec;
    wire prefetch_cached = |prefetch_cached_vec;
    wire fill_cached = |fill_cached_vec;
    wire prefetch_fill = prefetch_return & ~fill_cached;
    wire load_miss;

    // A store must not pass a read of its line: memory can sample the old
    // contents at request time. Wait for the prefetch to install, then retry
    // the store as a hit. Include a next-line read scheduled for this cycle.
    wire store_inflight = i_wen & (demand_duplicate[REQUEST_DEPTH] |
                          (prefetch_pending & (pending_addr == demand_line_addr)));

    // A pending prefetch has priority over the next demand. Tag lookup is
    // repeated at issue, and outstanding lines are not requested twice.
    wire prefetch_send = ~i_rst & prefetch_pending & ~prefetch_cached &
                         ~prefetch_duplicate[REQUEST_DEPTH];
    wire demand_room = (PREFETCH_EN == 0) ?
                       ((request_count < REQUEST_LIMIT) | request_pop) :
                       ((request_count < DEMAND_LIMIT) |
                        ((request_count == DEMAND_LIMIT) & request_pop));
    wire demand_accept = ~i_rst & load_miss &
                         ~prefetch_send & demand_room & ~demand_duplicate[REQUEST_DEPTH];
    // Use otherwise idle read bandwidth for a confirmed future load. Keep
    // two FIFO slots available for a demand and its ordinary next-line read.
    // Do not sample a line on the same edge a committing store changes it.
    wire hint_forwardable;
    wire hint_send = (LOAD_LOOKAHEAD != 0) & ~i_rst & i_hint_valid & ~prefetch_pending &
                     ~demand_accept & (request_count < 3'd2) & ~hint_forwardable &
                     ~prefetch_cached & ~prefetch_duplicate[REQUEST_DEPTH] &
                     ~(i_wen & (demand_line_addr == hint_line_addr));
    assign o_mem_rd = prefetch_send | demand_accept | hint_send;
    assign o_mem_rd_addr = prefetch_send ? pending_addr :
                           hint_send ? hint_line_addr : demand_line_addr;

    always @(posedge i_clk) begin
        if (i_rst) begin
            request_head <= 2'b0;
            request_tail <= 2'b0;
            request_count <= 3'b0;
            prefetch_pending <= 1'b0;
            pending_addr <= 32'b0;
        end else begin
            if (o_mem_rd)
                request_tail <= request_tail + 2'd1;
            if (request_pop)
                request_head <= request_head + 2'd1;
            case ({o_mem_rd, request_pop})
                2'b10: request_count <= request_count + 3'd1;
                2'b01: request_count <= request_count - 3'd1;
                default: request_count <= request_count;
            endcase
            // A skipped pending prefetch is consumed just like a sent one.
            // Its reserved slot ensures no additional queue wait is needed.
            prefetch_pending <= (PREFETCH_EN != 0) & (demand_accept | hint_send);
            if (demand_accept || hint_send)
                pending_addr <= o_mem_rd_addr + BLOCK_BYTES;
        end
    end

    genvar slot;
    generate
        for (slot = 0; slot < REQUEST_DEPTH; slot = slot + 1) begin : requests
            localparam [1:0] SLOT = slot;
            reg valid;
            reg is_prefetch;
            reg [31:0] addr;
            assign request_prefetch[slot] = is_prefetch;
            assign request_addr[slot] = addr;
            assign demand_duplicate[slot+1] = demand_duplicate[slot] |
                        (valid & (addr == demand_line_addr));
            assign prefetch_duplicate[slot+1] = prefetch_duplicate[slot] |
                        (valid & (addr == prefetch_lookup_addr));
            always @(posedge i_clk) begin
                if (i_rst) begin
                    valid <= 1'b0;
                    is_prefetch <= 1'b0;
                    addr <= 32'b0;
                end else if (o_mem_rd && (request_tail == SLOT)) begin
                    valid <= 1'b1;
                    is_prefetch <= prefetch_send | hint_send;
                    addr <= o_mem_rd_addr;
                end else if (request_pop && (request_head == SLOT)) begin
                    valid <= 1'b0;
                end
            end
        end
    endgenerate

  localparam LINE_BITS   = BLOCK_SIZE * 8;
  localparam WORDS       = BLOCK_SIZE / 4; // words per line
  localparam NUM_LINES   = (CACHE_SIZE * 1024) / BLOCK_SIZE;
  localparam WORD_BITS   = OFFSET_BITS - 2; // word in line
  localparam INDEX_BITS  = $clog2(NUM_SETS); // 0 if fully assoc.
  localparam TAG_BITS    = 32 - OFFSET_BITS - INDEX_BITS;

  //widths that cannot be zero.
  localparam IDX_W = (INDEX_BITS > 0) ? INDEX_BITS : 1;
  localparam WRD_W = (WORD_BITS  > 0) ? WORD_BITS  : 1;
  localparam WAY_W = (WAY_BITS   > 0) ? WAY_BITS   : 1;
  localparam AGE_W = WAY_W; // LRU age width

  localparam S_IDLE = 1'b0;   // ready for a CPU access
  localparam S_WAIT = 1'b1;   // load miss outstanding, waiting on i_mem_valid



  //address split: | tag | set index | word | byte | 
  wire [TAG_BITS-1:0] cpu_tag       = i_addr[31 -: TAG_BITS];
  wire [31:0]         cpu_line_addr = {i_addr[31:OFFSET_BITS], {OFFSET_BITS{1'b0}}};
  wire [IDX_W-1:0]    cpu_set;
  wire [WRD_W-1:0]    cpu_word;

  //controller state
  reg         state;
 
  // The queue owns every response, even after the demand has completed.
  // Discard an already-cached prefetch instead of overwriting newer stores.
  wire fill = demand_return | prefetch_fill;
  wire fill_is_demand = demand_return;
  wire [31:0] fill_addr = request_addr[request_head];
  wire [TAG_BITS-1:0] fill_tag = fill_addr[31 -: TAG_BITS];
  wire [IDX_W-1:0] fill_set;
  wire [IDX_W-1:0] prefetch_lookup_set;
  wire [TAG_BITS-1:0] prefetch_lookup_tag = prefetch_lookup_addr[31 -: TAG_BITS];

  generate
    if (INDEX_BITS > 0) begin : g_index
      assign cpu_set  = i_addr[OFFSET_BITS +: INDEX_BITS];
      assign fill_set = fill_addr[OFFSET_BITS +: INDEX_BITS];
      assign prefetch_lookup_set = prefetch_lookup_addr[OFFSET_BITS +: INDEX_BITS];
    end else begin : g_no_index
      assign cpu_set  = 1'b0;
      assign fill_set = 1'b0;
      assign prefetch_lookup_set = 1'b0;
    end
    if (WORD_BITS > 0) begin : g_word
      assign cpu_word = i_addr[2 +: WORD_BITS];
    end else begin : g_no_word
      assign cpu_word = 1'b0;
    end
  endgenerate

  // Collision option B: a fill owns the shared array/replacement port for
  // this cycle. Retry CPU accesses next cycle, including stores to a victim.

  wire idle   = (state == S_IDLE);
  wire cpu_go = idle & ~fill & ~store_inflight & ~i_rst;

  // The set whose replacement state and victim are used this cycle: the fill
  // set while a line is arriving, otherwise the CPU's set.
  wire [IDX_W-1:0] acc_set = fill ? fill_set : cpu_set;



  //storage and per-way reads.
  //one generate block per way, so any NUM_WAYS works

  wire [NUM_WAYS-1:0] hit_vec; // way w holds the CPU's line
  wire [NUM_WAYS-1:0] acc_valid; // valid bits of acc_set
 
  // OR chains: element w+1 folds in way w. At most one way is selected, so
  // the last element is the selected way's value.
  wire [WAY_W-1:0]     hit_way_c   [0:NUM_WAYS];
  wire [LINE_BITS-1:0] hit_line_c  [0:NUM_WAYS];
  wire [TAG_BITS-1:0]  vic_tag_c   [0:NUM_WAYS];
  wire [LINE_BITS-1:0] vic_line_c  [0:NUM_WAYS];
  wire                 vic_dirty_c [0:NUM_WAYS];
 
  assign hit_way_c[0]   = {WAY_W{1'b0}};
  assign hit_line_c[0]  = {LINE_BITS{1'b0}};
  assign vic_tag_c[0]   = {TAG_BITS{1'b0}};
  assign vic_line_c[0]  = {LINE_BITS{1'b0}};
  assign vic_dirty_c[0] = 1'b0;
 
  wire [WAY_W-1:0]     hit_way  = hit_way_c[NUM_WAYS];
  wire [LINE_BITS-1:0] hit_line = hit_line_c[NUM_WAYS];
  wire                 hit      = |hit_vec;
 
  wire [WAY_W-1:0]     victim;// way the fill goes into
  wire [TAG_BITS-1:0]  vic_tag   = vic_tag_c[NUM_WAYS];
  wire [LINE_BITS-1:0] vic_line  = vic_line_c[NUM_WAYS];
  wire                 vic_dirty = vic_dirty_c[NUM_WAYS]; // valid & dirty
 
  // CPU access outcomes (only while idle and no fill is using the arrays).
  wire load_hit   = cpu_go & i_ren & hit;
  wire stored_word_hit;
  wire [31:0] stored_word;
  wire forwarded_load = cpu_go & i_ren & ~hit & stored_word_hit;
  assign load_miss = cpu_go & i_ren & ~hit & ~stored_word_hit;
  wire store_hit  = cpu_go & i_wen & hit;
  wire store_miss = cpu_go & i_wen & ~hit;
 
  // A write-through, no-write-allocate store can leave a later load
  // waiting for a line that contains the word the CPU just supplied.
  // Keep complete words from accepted stores. L1 hits retain priority so
  // their replacement state is updated normally.
  generate
    if (FORWARD_STORES != 0) begin : g_store_buffer
      // XOR folding spreads power-of-two strides over the 64 slots.
      // Given this index and address[31:8], address[7:2] is unique.
      wire [5:0] index = i_addr[7:2] ^ i_addr[13:8];
      wire [56:0] entries [0:63]; // valid, address[31:8], word
      genvar slot_id;
      for (slot_id = 0; slot_id < 64; slot_id = slot_id + 1) begin : slot_view
        assign entries[slot_id] = i_sram_store[57*slot_id +: 57];
      end
      wire [56:0] entry = entries[index];
      wire [5:0] hint_index = i_hint_addr[7:2] ^ i_hint_addr[13:8];
      wire [56:0] hint_entry = entries[hint_index];
      assign stored_word_hit = entry[56] & (entry[55:32] == i_addr[31:8]);
      assign stored_word = entry[31:0];
      assign hint_forwardable = hint_entry[56] & (hint_entry[55:32] == i_hint_addr[31:8]);
      wire [31:0] byte_enable = {{8{i_mask[3]}}, {8{i_mask[2]}},
                                 {8{i_mask[1]}}, {8{i_mask[0]}}};
      wire [31:0] merged = (stored_word & ~byte_enable) | (i_wdata & byte_enable);
      assign o_sram_store_we = (store_hit | store_miss) & ((&i_mask) | stored_word_hit);
      assign o_sram_store_waddr = index;
      assign o_sram_store_wdata = {1'b1, i_addr[31:8], merged};
    end else begin : g_l1_only
      assign o_sram_store_we = 1'b0;
      assign o_sram_store_waddr = 6'd0;
      assign o_sram_store_wdata = 57'd0;
      assign stored_word_hit = 1'b0;
      assign stored_word = 32'd0;
      assign hint_forwardable = 1'b0;
    end
  endgenerate

  wire [LINE_BITS-1:0] store_line; // hit line with the store merged in
 
  genvar w;
  generate
    for (w = 0; w < NUM_WAYS; w = w + 1) begin : way
      localparam [WAY_W-1:0] ID = w;
 
      wire [NUM_SETS-1:0] valid, dirty;
      wire [TAG_BITS-1:0] tags [0:NUM_SETS-1];
      wire [LINE_BITS-1:0] data [0:NUM_SETS-1];
      genvar s;
      for (s = 0; s < NUM_SETS; s = s + 1) begin : line_view
        localparam LINE = (s << SRAM_WAY_BITS) + w;
        assign {valid[s], dirty[s], tags[s], data[s]} = i_sram_line[LINE*SRAM_LINE_W +: SRAM_LINE_W];
      end

      // CPU lookup port.
      assign hit_vec[w] = valid[cpu_set] & (tags[cpu_set] == cpu_tag);
      assign hit_way_c[w+1]  = hit_way_c[w]  | (hit_vec[w] ? ID : {WAY_W{1'b0}});
      // Fills return the word from memory and may write back the victim.
      // All other cycles read the CPU set, so both paths share one line mux.
      wire [LINE_BITS-1:0] selected_line = data[acc_set];
      assign hit_line_c[w+1] = hit_line_c[w] | (hit_vec[w] ? selected_line : {LINE_BITS{1'b0}});
      assign prefetch_cached_vec[w] = valid[prefetch_lookup_set] &
                                      (tags[prefetch_lookup_set] == prefetch_lookup_tag);
      assign fill_cached_vec[w] = valid[fill_set] & (tags[fill_set] == fill_tag);
 
      // Replacement / victim port.
      wire is_victim = (victim == ID);
      assign acc_valid[w]     = valid[acc_set];
      assign vic_tag_c[w+1]   = vic_tag_c[w]   | (is_victim ? tags[acc_set] : {TAG_BITS{1'b0}});
      assign vic_line_c[w+1]  = vic_line_c[w]  | (is_victim ? selected_line : {LINE_BITS{1'b0}});
      assign vic_dirty_c[w+1] = vic_dirty_c[w] | (is_victim & valid[acc_set] & dirty[acc_set]);
 
    end
  endgenerate

    //word select and store merge. word k of a line is bits [32k +: 32];
    //the variable select uses a concatenation instead of multiply.
  wire [31:0] hit_word;
  wire [31:0] fill_word;
  generate
    if (WORD_BITS > 0) begin : g_wsel
      assign hit_word  = hit_line[{cpu_word, 5'b00000} +: 32];
      assign fill_word = i_mem_rd_data[{cpu_word, 5'b00000} +: 32];
    end else begin : g_wsel1
      assign hit_word  = hit_line[31:0];
      assign fill_word = i_mem_rd_data[31:0];
    end
  endgenerate
 
  // The stored bytes over the old word.
  wire [31:0] merged_word;
  genvar b;
  generate
    for (b = 0; b < 4; b = b + 1) begin : g_merge
      assign merged_word[8*b +: 8] = i_mask[b] ? i_wdata[8*b +: 8] : hit_word[8*b +: 8];
    end
  endgenerate
 
  // Store-hit line and write-through byte enables, one word at a time.
  wire [BLOCK_SIZE-1:0] wt_be;
  genvar k;
  generate
    for (k = 0; k < WORDS; k = k + 1) begin : g_word_k
      localparam [WRD_W-1:0] WORD_ID = k;
      wire sel = (cpu_word == WORD_ID);
      assign store_line[32*k +: 32] = sel ? merged_word : hit_line[32*k +: 32];
      assign wt_be[4*k +: 4]        = sel ? i_mask : 4'b0000;
    end
  endgenerate

    
  //replacement. a hit or a fill touches its way. on a fill the victim
  //is the lowest-numbered invalid way, otherwise the policy's choice
  wire             touch_en  = fill | load_hit | store_hit;
  wire [WAY_W-1:0] touch_way = fill ? victim : hit_way;
  wire [WAY_W-1:0] policy_way; // LRU or PLRU choice, ignoring valid
 
  // Fill and store_hit are mutually exclusive (cpu_go requires ~fill).
  // A store hit retains its tag and merges bytes into the previous line.
  assign o_sram_line_we = fill | store_hit;
  generate
    if (NUM_WAYS == 1) assign o_sram_line_waddr = acc_set;
    else if (NUM_SETS == 1) assign o_sram_line_waddr = touch_way;
    else assign o_sram_line_waddr = {acc_set, touch_way};
  endgenerate
  assign o_sram_line_wdata = {1'b1, store_hit, fill ? fill_tag : cpu_tag,
                              fill ? i_mem_rd_data : store_line};

  wire [SRAM_REPL_W-1:0] repl [0:NUM_SETS-1];
  genvar set_id;
  generate
    for (set_id = 0; set_id < NUM_SETS; set_id = set_id + 1) begin : repl_view
      assign repl[set_id] = i_sram_repl[set_id*SRAM_REPL_W +: SRAM_REPL_W];
    end
  endgenerate
  assign o_sram_repl_we = (NUM_WAYS > 1) & touch_en;
  assign o_sram_repl_waddr = acc_set;
  generate
    if (NUM_WAYS == 1) begin : g_dm
      assign policy_way = 1'b0;
      assign o_sram_repl_wdata = 1'b0;
    end else if (EVICT_POLICY == 1) begin : g_plru
      plru_tree #(.NUM_WAYS(NUM_WAYS)) tree (
          .i_valid({NUM_WAYS{1'b1}}), .i_touch_way(touch_way),
          .i_tree(repl[acc_set]), .o_tree(o_sram_repl_wdata), .o_victim_way(policy_way)
      );
    end else begin : g_lru
      // Age zero is MRU. A touch ages each younger valid way, and a fill
      // into an invalid way ages every other valid way.
      localparam [AGE_W-1:0] OLDEST = NUM_WAYS - 1;
 
      wire [SRAM_REPL_W-1:0] ages = repl[acc_set];
      wire [SRAM_REPL_W-1:0] ages_next;
      assign o_sram_repl_wdata = ages_next;

      wire             touch_valid = acc_valid[touch_way];
      wire [AGE_W-1:0] t_age_c [0:NUM_WAYS];     // age of the touched way
      wire [WAY_W-1:0] lru_c   [0:NUM_WAYS];     // way whose age is OLDEST
      assign t_age_c[0] = {AGE_W{1'b0}};
      assign lru_c[0]   = {WAY_W{1'b0}};
      wire [AGE_W-1:0] t_age = t_age_c[NUM_WAYS];
 
      genvar a;
      for (a = 0; a < NUM_WAYS; a = a + 1) begin : g_age
        localparam [WAY_W-1:0] ID = a;
        wire [AGE_W-1:0] age  = ages[AGE_W*a +: AGE_W];
        wire             mine = (touch_way == ID);
        assign t_age_c[a+1] = t_age_c[a] | (mine ? age : {AGE_W{1'b0}});
        assign lru_c[a+1]   = lru_c[a]   | ((age == OLDEST) ? ID : {WAY_W{1'b0}});
        assign ages_next[AGE_W*a +: AGE_W] =
            mine                                                ? {AGE_W{1'b0}} :
            (acc_valid[a] & (~touch_valid | (age < t_age)))     ? age + 1'b1 :
                                                                  age;
      end
 
      assign policy_way = lru_c[NUM_WAYS];
 
    end
  endgenerate
 
  // Lowest-numbered invalid way first, else the policy's way. Built from the
  // top way down so the lowest invalid way wins.
  wire [WAY_W-1:0] victim_c [0:NUM_WAYS];
  assign victim_c[NUM_WAYS] = policy_way;
  generate
    for (w = 0; w < NUM_WAYS; w = w + 1) begin : g_victim
      localparam [WAY_W-1:0] ID = w;
      assign victim_c[w] = acc_valid[w] ? victim_c[w+1] : ID;
    end
  endgenerate
  assign victim = victim_c[0];
 
  //controller
  always @(posedge i_clk) 
  begin
    if (i_rst) 
    begin
      state     <= S_IDLE;
    end 
    else if (demand_accept)
    begin
      state     <= S_WAIT;
    end 
    else if (fill && fill_is_demand)
    begin
      state     <= S_IDLE;
    end
  end

// If a queued prefetch returns as its load reaches the head, the
// arriving word is already usable. The arbiter still controls completion.
wire demand_done = demand_return | (idle & i_ren & prefetch_fill & (cpu_line_addr == fill_addr));

assign o_ready = ~i_rst & (~(i_ren | i_wen) | load_hit | forwarded_load | store_hit | store_miss | demand_done);
assign o_rdata = demand_done ? fill_word : forwarded_load ? stored_word : hit_word;

  //memory port
  // Reads are issued and tracked by the demand/prefetch queue above.
 
  // Write: either the dirty victim of a fill (whole line), or a store miss
  // written through without allocating (only the stored bytes). They never
  // overlap because a store only proceeds when no fill is happening.
  wire [31:0] vic_addr;
  generate
    if (INDEX_BITS > 0) begin : g_vaddr
      assign vic_addr = {vic_tag, fill_set, {OFFSET_BITS{1'b0}}};
    end else begin : g_vaddr_fa
      assign vic_addr = {vic_tag, {OFFSET_BITS{1'b0}}};
    end
  endgenerate
 
  wire write_back = fill & vic_dirty;
 
  assign o_mem_wr      = write_back | store_miss;
  assign o_mem_wr_addr = write_back ? vic_addr : cpu_line_addr;
  assign o_mem_wr_data = write_back ? vic_line : {WORDS{i_wdata}};
  assign o_mem_wr_be   = write_back ? {BLOCK_SIZE{1'b1}} : wt_be;
 
endmodule



`default_nettype wire
