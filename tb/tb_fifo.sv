module tb_fifo #(WIDTH = 8, DEPTH = 16);
    // localparam WIDTH = 8, DEPTH = 16;   // TODO 5 (a) changes this line
    logic clk = 0, rst, wr_en, rd_en;
    logic [WIDTH-1:0] din, dout;
    logic full, empty;

    fifo #(.WIDTH(WIDTH), .DEPTH(DEPTH)) dut (.*);   // connects ports by name

    always #5 clk = ~clk;                            // 100 MHz clock

    logic [WIDTH-1:0] model[$];    // reference model: a queue
    logic [WIDTH-1:0] model_dout;     // the value popped from the model
    bit model_empty = 1;   // model is empty if model.size() == 0
    bit model_full = 0;    // model is full if model.size() == DEPTH
    bit check_due = 0;    // 1 = a read was accepted last cycle, so check dout now
    int errors = 0, checks = 0;
    int full_hits = 0, empty_hits = 0;
    int both_ops = 0;   // simple coverage counters
    bit write_accept = 0; // 1 = a write was accepted this cycle 
    bit read_accept = 0; // 1 = a read was accepted this cycle
    int holes = 0; 

    task automatic check_dout ();
        if (check_due) begin
            checks++;
            if (dout !== model_dout) begin
                $error("FAIL: dout %0h != model %0h", dout, model_dout);
                errors++;
            end
        end
        check_due = 0;
    endtask

    task automatic run_phase (int write_p, int read_p, int cycles);
        // TODO 2: loop for `cycles` cycles (set by each call). Each cycle:
        repeat (cycles) begin
            @(negedge clk);
            //   - count full and empty hits
            if (model_full) full_hits++;
            if (model_empty) empty_hits++;
            //   - count cycles where both operations accepted
            if (write_accept && read_accept) both_ops++;
            //   - pick wr_en and rd_en randomly
            wr_en = $urandom_range(0, 99) < write_p;
            rd_en = $urandom_range(0, 99) < read_p;
            //   - pick din randomly
            din = $urandom;
            //   - wait for the clock edge
            @(posedge clk);
            check_dout ();

            model_full = (model.size() == DEPTH);
            model_empty = (model.size() == 0);
            write_accept = wr_en && !model_full;
            read_accept = rd_en && !model_empty;

            //   - update the model: push_back on a successful write,
            //     pop_front on a successful read
            if (write_accept) model.push_back(din);
            if (read_accept) begin
                model_dout = model.pop_front();
                check_due = 1;   // check on the next cycle
            end
        end
        endtask

    
    initial begin
        $display("=================================================="); 
        $display("Testing FIFO with WIDTH=%0d, DEPTH=%0d", WIDTH, DEPTH);
        $display("==================================================");
        // TODO 1: reset for a few cycles, then release
        rst = 1;
        wr_en = 0;
        rd_en = 0;
        din = 0;
        repeat (3) @(posedge clk);
        repeat (1) @(negedge clk);
        rst = 0;

        // Phase lengths: fill/drain phases scale with DEPTH (filling at
        // 80/20 takes ~1.7*DEPTH cycles, then it should stay full a while);
        // +100 keeps small FIFOs from getting very short phases.
        run_phase (50, 50, 4*DEPTH + 100);    // balanced traffic
        run_phase (80, 20, 4*DEPTH + 100);    // fill up, then sit at full
        run_phase (20, 80, 4*DEPTH + 100);    // drain, then sit at empty
        run_phase (100, 100, 200);            // r+w every cycle: fill level doesn't change, so a fixed length is enough
        
        // TODO 3: print a summary and $finish
        @(posedge clk);
        check_dout ();
        if (full_hits == 0) begin
            $display("COVERAGE HOLE: never hit full");
            holes++;
        end
        if (empty_hits == 0) begin
            $display("COVERAGE HOLE: never hit empty");
            holes++;
        end
        if (DEPTH > 1 && both_ops == 0) begin
            $display("COVERAGE HOLE: never accepted both read and write in same cycle");
            holes++;
        end

        $display("==================================================");
        if (errors == 0 && checks > 0 && holes == 0) $display("PASS: %0d reads checked, 0 errors", checks);
        else $display("FAIL: %0d reads checked, %0d errors, %0d holes", checks, errors, holes);

        $display("Coverage: %0d full hits, %0d empty hits, %0d both_ops", full_hits, empty_hits, both_ops);
        $display("==================================================");
        $finish;
    end

    // TODO 4: assertions, checked every clock cycle:
    //   - full  matches (model.size() == DEPTH)
    //   - empty matches (model.size() == 0)
    //   - full and empty are never both high
    // Immediate Model Assertion used first:
    always @(negedge clk) begin
        if (!rst) begin
            a_full:assert (full == (model.size() == DEPTH)) else begin
                 $error("full mismatch: dut %0b, model %0b", full, model.size() == DEPTH);
                 errors++;
            end
            a_empty:assert (empty == (model.size() == 0)) else begin
                 $error("empty mismatch: dut %0b, model %0b", empty, model.size() == 0);
                 errors++;
            end
        end
    end
    // Concurrent Assertion used second:
    property p_full_empty_never_both;
        @(posedge clk) disable iff (rst) !(full && empty);
    endproperty
    a_full_empty_never_both: assert property (p_full_empty_never_both) else begin
        $error("full and empty both high");
        errors++;
    end

    property p_no_overflow;
        @(posedge clk) disable iff (rst) (full && wr_en && !rd_en) |=> full;
    endproperty
    a_no_overflow: assert property (p_no_overflow) else begin
        $error("overflow: write attempted when full with no read");
        errors++;
    end

    property p_no_underflow;
        @(posedge clk) disable iff (rst) (empty && rd_en && !wr_en) |=> empty;
    endproperty
    a_no_underflow: assert property (p_no_underflow) else begin
        $error("underflow: read attempted when empty");
        errors++;
    end

    property p_write_stored;
        @(posedge clk) disable iff (rst) (empty && wr_en) |=> (!empty);
    endproperty
    a_write_stored: assert property (p_write_stored) else begin
        $error("write into empty fifo did not store data");
        errors++;
    end

    property p_read_freeslot;
        @(posedge clk) disable iff (rst) (full && rd_en) |=> (!full);
    endproperty
    a_read_freeslot: assert property (p_read_freeslot) else begin
        $error("read attempted but slot not freed");
        errors++;
    end

    property p_dout_holds;
        @(posedge clk) disable iff (rst) !(rd_en && !empty) |=> ($stable(dout));
    endproperty
    a_dout_holds: assert property (p_dout_holds) else begin
        $error("dout changed when no read");
        errors++;
    end

    property p_rst_holds;
        @(posedge clk) (rst) |=> (full == 0 && empty == 1);
    endproperty
    a_rst_holds: assert property (p_rst_holds) else begin
        $error("reset failed to clear full/empty");
        errors++;
    end

    // TODO 5: run the same test at several depths
    //   The test above only ever checks DEPTH = 16. The FIFO supports any
    //   DEPTH >= 1, so check the depths that exercise different logic:
    //     DEPTH = 1         always either empty or full (AW is forced to 1)
    //     DEPTH = 3, 5, 12  non-power-of-two: next_ptr wraps at DEPTH-1
    //     DEPTH = 16        power of two: the original case still works
    //   (a) Make WIDTH and DEPTH overridable: turn the localparam on line 2
    //       into module parameters with default values.
    //       Hint: module tb_fifo #( ... );
    //   (b) Print WIDTH and DEPTH at the start of the run, so each log
    //       says which configuration it tested.
    //   (c) Make sure every depth really reaches full AND empty. With 50/50
    //       random wr_en/rd_en, a deep FIFO rarely fills up.
    //       Hint: change the write/read odds for part of the run.
    //   (d) Make coverage part of PASS/FAIL: if full_hits or empty_hits is
    //       0, the wrap was never tested, so the run shouldn't pass.
    //       Careful: at DEPTH = 1 a successful read and write in the same
    //       cycle is impossible, so both_ops is always 0 there.
    //   (e) Run once per depth, overriding the parameter at elaboration:
    //         xelab tb_fifo -s tb_d3 -generic_top '"DEPTH=3"'
    //         xsim tb_d3 -R
    //       Keep the inner quotes. A PowerShell foreach loop over the
    //       depths saves retyping.
    //   (f) Prove it can fail: in fifo.v, temporarily compare the wrap check
    //       against DEPTH instead of DEPTH-1. DEPTH = 3 should now FAIL.
    //       DEPTH = 16 will probably still pass. Work out why.

endmodule
