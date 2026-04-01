// ============================================================
// LRU Cache - Device Under Test (DUT)
// Project: SystemVerilog-based LRU Cache Environment
// Course: EC362AI - SystemVerilog for Design and Verification
// ============================================================

module lru #(
    parameter ADDR_WIDTH = 8,   // 8-bit address
    parameter DATA_WIDTH = 32,  // 32-bit data
    parameter NUM_SETS   = 4,   // number of sets
    parameter NUM_WAYS   = 8    // associativity
) (
    input  logic                    clk,
    input  logic                    rst,
    input  logic                    read_en,
    input  logic                    write_en,
    input  logic [ADDR_WIDTH-1:0]   addr,
    input  logic [DATA_WIDTH-1:0]   wdata,
    output logic [DATA_WIDTH-1:0]   rdata,
    output logic                    hit
);

    // Cache line structure
    typedef struct packed {
        logic                              valid;
        logic [ADDR_WIDTH-1:$clog2(NUM_SETS)] tag;
        logic [DATA_WIDTH-1:0]             data;
    } cache_line_t;

    // Cache memory and LRU tracking
    cache_line_t cache [NUM_SETS][NUM_WAYS];

    logic [$clog2(NUM_WAYS)-1:0] hit_way;

    // Index and Tag Extraction
    logic [$clog2(NUM_SETS)-1:0]              index;
    logic [ADDR_WIDTH-1:$clog2(NUM_SETS)]     tag;

    assign index = addr[$clog2(NUM_SETS)-1:0];
    assign tag   = addr[ADDR_WIDTH-1:$clog2(NUM_SETS)];

    // Pseudo-LRU Tree (7 bits per set for 8-way)
    logic [6:0] plru_tree [NUM_SETS];

    // -------------------------------------------------------
    // Function: Get PLRU victim way
    // -------------------------------------------------------
    function automatic logic [2:0] get_plru_victim(input logic [6:0] t);
        logic [2:0] way;
        // Traverse from root to leaf using direction bits
        way[2] = ~t[0];                                        // n0
        way[1] = (way[2] == 0) ? ~t[1] : ~t[2];              // n1 or n2
        way[0] = (way[2:1] == 2'b00) ? ~t[3] :               // n3
                 (way[2:1] == 2'b01) ? ~t[4] :               // n4
                 (way[2:1] == 2'b10) ? ~t[5] : ~t[6];        // n5 or n6
        return way;
    endfunction

    // -------------------------------------------------------
    // Function: Update PLRU Tree
    // -------------------------------------------------------
    function automatic logic [6:0] update_plru_tree(
        input logic [6:0] t,
        input logic [2:0] way
    );
        logic [6:0] n = t;
        case (way)
            3'd0: begin n[0]=1; n[1]=1; n[3]=1; end
            3'd1: begin n[0]=1; n[1]=1; n[3]=0; end
            3'd2: begin n[0]=1; n[1]=0; n[4]=1; end
            3'd3: begin n[0]=1; n[1]=0; n[4]=0; end
            3'd4: begin n[0]=0; n[2]=1; n[5]=1; end
            3'd5: begin n[0]=0; n[2]=1; n[5]=0; end
            3'd6: begin n[0]=0; n[2]=0; n[6]=1; end
            3'd7: begin n[0]=0; n[2]=0; n[6]=0; end
        endcase
        return n;
    endfunction

    // -------------------------------------------------------
    // Read Logic (Registered outputs)
    // -------------------------------------------------------
    always_ff @(posedge clk or posedge rst) begin
        if (rst) begin
            rdata <= 0;
            hit   <= 0;
        end else if (read_en) begin
            hit   <= 0;
            rdata <= 0;
            for (int i = 0; i < NUM_WAYS; i++) begin
                if (cache[index][i].valid && cache[index][i].tag == tag) begin
                    hit      <= 1;
                    rdata    <= cache[index][i].data;
                    hit_way  <= i;
                    plru_tree[index] <= update_plru_tree(plru_tree[index], hit_way);
                end
            end
        end else begin
            hit   <= 0;
            rdata <= 0;
        end
    end

    // -------------------------------------------------------
    // Write Logic and LRU Update
    // -------------------------------------------------------
    always_ff @(posedge clk or posedge rst) begin
        if (rst) begin
            for (int i = 0; i < NUM_SETS; i++) begin
                for (int j = 0; j < NUM_WAYS; j++) begin
                    cache[i][j].valid <= 0;
                    cache[i][j].tag   <= 0;
                    cache[i][j].data  <= 0;
                end
            end
        end else if (write_en) begin
            bit updated = 0;
            for (int i = 0; i < NUM_WAYS; i++) begin
                if (cache[index][i].valid && cache[index][i].tag == tag) begin
                    cache[index][i].data <= wdata;
                    updated  = 1;
                    hit_way  <= i;
                    plru_tree[index] <= update_plru_tree(plru_tree[index], hit_way);
                end
            end
            if (!updated) begin
                automatic logic [2:0] victim_way = get_plru_victim(plru_tree[index]);
                cache[index][victim_way].valid <= 1;
                cache[index][victim_way].tag   <= tag;
                cache[index][victim_way].data  <= wdata;
            end
        end
    end

endmodule
