// ============================================================
// LRU Cache Verification Environment
// Project: SystemVerilog-based LRU Cache Environment
// Course: EC362AI - SystemVerilog for Design and Verification
// Includes: Interface, DUT (interface version), Transaction
//           Classes, Driver, Monitor, Scoreboard, Test Program,
//           Top Module
// ============================================================


// ============================================================
// Interface
// ============================================================

interface lru_if #(
    parameter ADDR_WIDTH = 8,
    parameter DATA_WIDTH = 32
);
    logic                    clk;
    logic                    rst;
    logic                    read_en;
    logic                    write_en;
    logic [ADDR_WIDTH-1:0]   addr;
    logic [DATA_WIDTH-1:0]   wdata;
    logic [DATA_WIDTH-1:0]   rdata;
    logic                    hit;

    modport dut (input  clk, rst, read_en, write_en, addr, wdata,
                 output rdata, hit);

    modport tb  (output clk, rst, read_en, write_en, addr, wdata,
                 input  rdata, hit);
endinterface


// ============================================================
// LRU Cache Module (Interface version - used in environment)
// ============================================================

module lru #(
    parameter ADDR_WIDTH = 8,
    parameter DATA_WIDTH = 32,
    parameter NUM_SETS   = 4,
    parameter NUM_WAYS   = 8
) (
    lru_if.dut intf
);

    typedef struct packed {
        logic                                  valid;
        logic [ADDR_WIDTH-1:$clog2(NUM_SETS)]  tag;
        logic [DATA_WIDTH-1:0]                 data;
    } cache_line_t;

    cache_line_t cache [NUM_SETS][NUM_WAYS];

    logic [$clog2(NUM_WAYS)-1:0] hit_way;
    logic [6:0]                  plru_tree [NUM_SETS];

    logic [$clog2(NUM_SETS)-1:0]           index;
    logic [ADDR_WIDTH-1:$clog2(NUM_SETS)]  tag;

    assign index = intf.addr[$clog2(NUM_SETS)-1:0];
    assign tag   = intf.addr[ADDR_WIDTH-1:$clog2(NUM_SETS)];

    function automatic logic [2:0] get_plru_victim(input logic [6:0] t);
        logic [2:0] way;
        way[2] = ~t[0];
        way[1] = (way[2] == 0) ? ~t[1] : ~t[2];
        way[0] = (way[2:1] == 2'b00) ? ~t[3] :
                 (way[2:1] == 2'b01) ? ~t[4] :
                 (way[2:1] == 2'b10) ? ~t[5] : ~t[6];
        return way;
    endfunction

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

    initial begin
        foreach (plru_tree[i]) begin
            plru_tree[i] = 7'b0;
        end
    end

    // Read Logic
    always_ff @(posedge intf.clk or posedge intf.rst) begin
        if (intf.rst) begin
            intf.rdata <= 0;
            intf.hit   <= 0;
            foreach (cache[i,j]) begin
                cache[i][j].valid <= 0;
                cache[i][j].tag   <= 0;
                cache[i][j].data  <= 0;
            end
        end else if (intf.read_en) begin
            intf.hit <= 0;
            for (int i = 0; i < NUM_WAYS; i++) begin
                if (cache[index][i].valid && cache[index][i].tag == tag) begin
                    intf.hit   <= 1;
                    intf.rdata <= cache[index][i].data;
                    hit_way    <= i;
                    plru_tree[index] <= update_plru_tree(plru_tree[index], hit_way);
                end
            end
        end else if (intf.write_en) begin
            bit updated = 0;
            for (int i = 0; i < NUM_WAYS; i++) begin
                if (cache[index][i].valid && cache[index][i].tag == tag) begin
                    cache[index][i].data <= intf.wdata;
                    updated  = 1;
                    hit_way  <= i;
                    plru_tree[index] <= update_plru_tree(plru_tree[index], hit_way);
                end
            end
            if (!updated) begin
                automatic logic [2:0] victim_way = get_plru_victim(plru_tree[index]);
                cache[index][victim_way].valid <= 1;
                cache[index][victim_way].tag   <= tag;
                cache[index][victim_way].data  <= intf.wdata;
            end
        end
    end

endmodule


// ============================================================
// Transaction Classes
// ============================================================

class base_pkt;
    rand bit           write;
    rand bit           read;
    rand logic [7:0]   addr;
    rand logic [31:0]  wdata;

    // Only one of read/write active at a time
    constraint c_read_write {
        read != write;
        read || write;
    }

    // Reduced address range for better hit rate
    constraint c_addr_range {
        addr inside {[0:63]};
    }

    // Varied data patterns
    constraint c_wdata_variety {
        wdata dist {
            32'h00000000 := 1,
            32'hFFFFFFFF := 1,
            32'hAAAAAAAA := 1,
            32'h55555555 := 1,
            [32'h00000001:32'hFFFFFFFE] := 6
        };
    }

    function void print_pkt(string prefix = "");
        $display("%s [PKT] write=%0b, read=%0b, addr=0x%02h, wdata=0x%08h",
                 prefix, write, read, addr, wdata);
    endfunction
endclass


class base_pkt1;
    logic [31:0] rdata;
    logic        hit;

    function void print_rsp(string prefix = "");
        $display("%s [RSP] rdata=0x%08h, hit=%0b", prefix, rdata, hit);
    endfunction
endclass


// ============================================================
// Driver
// ============================================================

class driver;
    virtual lru_if.tb intf;
    mailbox           drv2sb_mbx;

    function new(virtual lru_if.tb intf, mailbox drv2sb_mbx);
        this.intf       = intf;
        this.drv2sb_mbx = drv2sb_mbx;
    endfunction

    task drive(input base_pkt req);
        // Setup signals before clock edge
        @(posedge intf.clk);
        intf.write_en <= 0;
        intf.read_en  <= 0;
        intf.addr     <= req.addr;
        intf.wdata    <= req.wdata;

        // Apply the operation
        @(posedge intf.clk);
        intf.write_en <= req.write;
        intf.read_en  <= req.read;

        // Send to scoreboard
        drv2sb_mbx.put(req);
        req.print_pkt("[DRV]");

        // Hold for one cycle then deassert
        @(posedge intf.clk);
        intf.write_en <= 0;
        intf.read_en  <= 0;
    endtask
endclass


// ============================================================
// Monitor
// ============================================================

class monitor;
    virtual lru_if.tb intf;
    mailbox           mon2sb_mbx;
    base_pkt1         rsp;

    function new(virtual lru_if.tb intf, mailbox mon2sb_mbx);
        this.intf       = intf;
        this.mon2sb_mbx = mon2sb_mbx;
    endfunction

    task run();
        forever begin
            @(posedge intf.clk);
            #1; // Small delay to ensure signals are stable
            rsp       = new();
            rsp.rdata = intf.rdata;
            rsp.hit   = intf.hit;
            mon2sb_mbx.put(rsp);
            rsp.print_rsp("[MON]");
        end
    endtask
endclass


// ============================================================
// Scoreboard
// ============================================================

class scoreboard;
    mailbox drv2sb_mbx;
    mailbox mon2sb_mbx;

    base_pkt  req;
    base_pkt1 rsp;

    logic [31:0] model [256];
    bit          valid [256];

    int error_count  = 0;
    int total_checks = 0;
    int read_count   = 0;
    int write_count  = 0;
    int hit_count    = 0;
    int miss_count   = 0;

    // Functional coverage group
    covergroup cg;
        option.per_instance = 1;
        option.name         = "lru_coverage";

        read_write_cp: coverpoint {req.read, req.write} {
            bins read_only  = {2'b10};
            bins write_only = {2'b01};
            illegal_bins invalid = {2'b00, 2'b11};
        }

        hit_miss_cp: coverpoint rsp.hit {
            bins hit  = {1};
            bins miss = {0};
        }

        address_cp: coverpoint req.addr {
            bins low_addr  = {[0:15]};
            bins mid_addr  = {[16:31]};
            bins high_addr = {[32:63]};
        }

        data_patterns_cp: coverpoint req.wdata {
            bins zero       = {32'h00000000};
            bins all_ones   = {32'hFFFFFFFF};
            bins pattern_aa = {32'hAAAAAAAA};
            bins pattern_55 = {32'h55555555};
            bins others     = default;
        }

        // Cross coverage
        addr_hit_cross: cross address_cp,    hit_miss_cp;
        rw_hit_cross:   cross read_write_cp, hit_miss_cp;
    endgroup

    function new(mailbox drv2sb_mbx, mailbox mon2sb_mbx);
        this.drv2sb_mbx = drv2sb_mbx;
        this.mon2sb_mbx = mon2sb_mbx;
        cg = new;
        foreach (model[i]) begin
            model[i] = 0;
            valid[i] = 0;
        end
    endfunction

    task run();
        forever begin
            drv2sb_mbx.get(req);
            mon2sb_mbx.get(rsp);
            total_checks++;

            if (req.write) begin
                write_count++;
                model[req.addr] = req.wdata;
                valid[req.addr] = 1;
                $display("[SB] Write operation: addr=0x%02h, data=0x%08h",
                         req.addr, req.wdata);
            end

            if (req.read) begin
                read_count++;
                if (rsp.hit) hit_count++;
                else         miss_count++;

                if (valid[req.addr]) begin
                    if (model[req.addr] != rsp.rdata || !rsp.hit) begin
                        error_count++;
                        $error("[SB] MISMATCH: addr=0x%02h, expected=0x%08h, got=0x%08h, hit=%0b",
                               req.addr, model[req.addr], rsp.rdata, rsp.hit);
                    end else begin
                        $display("[SB] PASS: addr=0x%02h, data=0x%08h",
                                 req.addr, rsp.rdata);
                    end
                end else begin
                    if (rsp.hit) begin
                        error_count++;
                        $error("[SB] Unexpected HIT on uninitialized address 0x%02h", req.addr);
                    end else begin
                        $display("[SB] Expected MISS on uninitialized address 0x%02h", req.addr);
                    end
                end
            end

            cg.sample();
        end
    endtask

    function void print_final_stats();
        $display("\n=== FINAL STATISTICS ===");
        $display("Total Operations : %0d", total_checks);
        $display("Writes           : %0d", write_count);
        $display("Reads            : %0d", read_count);
        $display("Hits             : %0d", hit_count);
        $display("Misses           : %0d", miss_count);
        $display("Errors           : %0d", error_count);
        $display("Coverage         : %0.2f%%", cg.get_coverage());
        $display("========================\n");
    endfunction
endclass


// ============================================================
// Test Program
// ============================================================

program test (lru_if.tb intf);

    mailbox drv2sb_mbx = new();
    mailbox mon2sb_mbx = new();

    driver     drv;
    monitor    mon;
    scoreboard sb;

    initial begin
        drv = new(intf, drv2sb_mbx);
        mon = new(intf, mon2sb_mbx);
        sb  = new(drv2sb_mbx, mon2sb_mbx);

        fork
            mon.run();
            sb.run();
        join_none

        run_test();

        // Final statistics
        #50;
        sb.print_final_stats();
        $display("Generating coverage report...");
        $finish();
    end

    task run_test();
        $display("Starting directed tests...");

        // Phase 1: Write some data
        repeat(10) begin
            base_pkt req = new();
            assert(req.randomize() with {
                write == 1;
                read  == 0;
                addr inside {[0:31]};
            });
            drv.drive(req);
        end

        // Phase 2: Read the written data (should hit)
        repeat(15) begin
            base_pkt req = new();
            assert(req.randomize() with {
                read  == 1;
                write == 0;
                addr inside {[0:31]};
            });
            drv.drive(req);
        end

        // Phase 3: Mixed read/write operations
        repeat(25) begin
            base_pkt req = new();
            assert(req.randomize() with {
                addr inside {[0:63]};
            });
            drv.drive(req);
        end

        // Phase 4: Test cache eviction (write beyond cache capacity)
        repeat(15) begin
            base_pkt req = new();
            assert(req.randomize() with {
                write == 1;
                read  == 0;
                addr inside {[64:127]};
            });
            drv.drive(req);
        end

        // Phase 5: Read evicted data (should miss)
        repeat(10) begin
            base_pkt req = new();
            assert(req.randomize() with {
                read  == 1;
                write == 0;
                addr inside {[0:31]};
            });
            drv.drive(req);
        end

        $display("Test completed successfully!");

        // Wait for all transactions to complete
        #100;
    endtask

endprogram


// ============================================================
// Top Module
// ============================================================

module top;

    lru_if intf();
    lru    dut (.intf(intf));
    test   tb  (.intf(intf));

    // Clock generator
    initial begin
        intf.clk = 0;
        forever #5 intf.clk = ~intf.clk;
    end

    // Reset sequence
    initial begin
        intf.rst      = 1;
        intf.read_en  = 0;
        intf.write_en = 0;
        intf.addr     = 0;
        intf.wdata    = 0;
        repeat(3) @(posedge intf.clk);
        intf.rst = 0;

        // Simulation timeout
        #2000;
        $finish();
    end

    // VCD dump for waveform analysis
    initial begin
        $dumpfile("lru_cache.vcd");
        $dumpvars(0, top);
    end

endmodule
