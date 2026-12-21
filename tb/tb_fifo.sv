module tb_fifo #(WIDTH = 8, DEPTH = 16);
    // localparam WIDTH = 8, DEPTH = 16;   // TODO 5 (a) changes this line
    localparam logic [WIDTH-1:0] ALL_ONES = '1;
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
    //int full_hits = 0, empty_hits = 0;
    int both_ops = 0;   // simple coverage counters
    bit write_accept = 0; // 1 = a write was accepted this cycle 
    bit read_accept = 0; // 1 = a read was accepted this cycle
    int holes = 0; 
    int model_size = 0; // for coverage

    class stimulus;
        rand bit wr_en, rd_en;
        rand bit [WIDTH-1:0] data;
        rand enum {ZERO, ONES, RANDOM} data_type;   // bias data towards corner values
        constraint data_bias {
            data_type dist { ZERO := 10, ONES := 10, RANDOM := 80 };
            if (data_type == ZERO) data == 0;
            else if (data_type == ONES) data == {WIDTH{1'b1}};
        }
        int write_p, read_p;   // percentages for the dist
        constraint write_read_dist {
            wr_en dist { 0 := (100 - write_p), 1 := write_p };
            rd_en dist { 0 := (100 - read_p), 1 := read_p };
        }
    endclass

    stimulus stim = new();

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

    covergroup cg_fifo;
        cp_level: coverpoint model_size {
            bins empty = {0};
            bins full = {DEPTH};
            bins somewhere_in_between = {[0:DEPTH]} with (item != 0 && item != DEPTH);
        }
        cp_full_empty: coverpoint model_size {
            bins full = {DEPTH};
            bins empty = {0};
        }
        cp_wr_en: coverpoint wr_en;
        cp_rd_en: coverpoint rd_en;
        cp_cross: cross cp_full_empty, cp_wr_en, cp_rd_en;
        cp_din: coverpoint din  iff (write_accept) {
            bins all_zeros = {0};
            bins all_ones = {ALL_ONES};
        }
    endgroup

    cg_fifo cg_fifo_inst = new();

    task automatic run_phase (int write_p, int read_p, int cycles, bit drain = 0);
        int ok = 0;
        stim.write_p = write_p;
        stim.read_p = read_p;
        // TODO 2: loop for `cycles` cycles (set by each call). Each cycle:
        repeat (cycles) begin
            @(negedge clk);
            //   - count full and empty hits
            // if (model_full) full_hits++;
            // if (model_empty) empty_hits++;
            //   - count cycles where both operations accepted
            if (write_accept && read_accept) both_ops++;
            //   - pick wr_en and rd_en randomly
            if (drain) ok = stim.randomize() with { wr_en == 0; };   // drain phase: no writes
            else ok = stim.randomize();
            if (!ok) begin
                $error("randomize failed: write_p=%0d, read_p=%0d", write_p, read_p);
                errors++;
            end
            wr_en = stim.wr_en;
            rd_en = stim.rd_en;
            din = stim.data;
            // wr_en = $urandom_range(0, 99) < write_p;
            // rd_en = $urandom_range(0, 99) < read_p;
            //   - pick din randomly
            // din = $urandom;
            //   - wait for the clock edge
            @(posedge clk);
            check_dout ();

            model_full = (model.size() == DEPTH);
            model_empty = (model.size() == 0);
            write_accept = wr_en && !model_full;
            read_accept = rd_en && !model_empty;

            model_size = model.size();
            cg_fifo_inst.sample();   // sample the covergroup every cycle, after model_full/model_empty are calculated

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
        run_phase (0, 100, DEPTH, 1); // Drain call, checks 
        // TODO 3: print a summary and $finish
        @(posedge clk);
        check_dout ();
        //   $display("PASS: %0d reads checked, 0 errors", checks); or FAIL
        // if (full_hits == 0) begin
        //     $display("COVERAGE HOLE: never hit full");
        //     holes++;
        // end
        // if (empty_hits == 0) begin
        //     $display("COVERAGE HOLE: never hit empty");
        //     holes++;
        // end
        if (DEPTH > 1 && both_ops == 0) begin
            $display("COVERAGE HOLE: never accepted both read and write in same cycle");
            holes++;
        end

        if (model.size() != 0) begin
            $display("unchecked data left in model");
            holes++;
        end

        $display("Coverage: %0.1f%%", cg_fifo_inst.get_coverage());
        if (cg_fifo_inst.get_coverage() < 100.0) begin
            $display("COVERAGE HOLE: coverage below 100%%");
            $display("Coverpoint cp_level: %0.1f%%", cg_fifo_inst.cp_level.get_coverage());
            $display("Coverpoint cp_full_empty: %0.1f%%", cg_fifo_inst.cp_full_empty.get_coverage());
            $display("Coverpoint cp_wr_en: %0.1f%%", cg_fifo_inst.cp_wr_en.get_coverage());
            $display("Coverpoint cp_rd_en: %0.1f%%", cg_fifo_inst.cp_rd_en.get_coverage());
            $display("Coverpoint cp_cross: %0.1f%%", cg_fifo_inst.cp_cross.get_coverage());
            $display("Coverpoint cp_din: %0.1f%%", cg_fifo_inst.cp_din.get_coverage());
            holes++;
        end

        $display("==================================================");
        if (errors == 0 && checks > 0 && holes == 0) $display("PASS: %0d reads checked, 0 errors", checks);
        else $display("FAIL: %0d reads checked, %0d errors, %0d holes", checks, errors, holes);
        $display("model.size() = %0d", model.size());

        //$display("Coverage: %0d full hits, %0d empty hits, %0d both_ops", full_hits, empty_hits, both_ops);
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


    // TODO 6: Covergroups
    //   Replace the hand-written counters (full_hits, empty_hits, both_ops)
    //   with a covergroup, and cover the corner cases they miss.
    //   (a) Declare a covergroup at module level (like a task, not inside
    //       initial). Look up: covergroup ... endgroup, coverpoint, bins.
    //   (b) Choose WHEN it samples. You can give it a clock event, but think
    //       back to the TODO 4 race. Hint: give it no event and call its
    //       .sample() yourself, inside run_phase, at the same point where the
    //       model makes its accept decisions (after model_full/model_empty
    //       are calculated, before the push/pop).
    //   (c) A covergroup must be created before use, like a class object.
    //       Look up how to call new() for it, and where that has to happen.
    //   (d) Coverpoints to write:
    //         - fill level BEFORE this edge, with bins for empty, "somewhere
    //           in between" and full. Hint: a covergroup can't easily call
    //           model.size(), so copy it into an int variable first and
    //           cover that variable.
    //         - wr_en (attempted or not) and rd_en (attempted or not).
    //   (e) A cross of fill level x wr_en x rd_en. Look up: cross. It gives
    //       you the corners in one line: write attempted while full, read
    //       attempted while empty, both while full, both while empty.
    //   (f) DEPTH = 1 again: there is no "in between" fill level, so that
    //       bin can never be hit. Look up ignore_bins, or think about how
    //       the bin's range behaves when DEPTH is 1.
    //   (g) Read the result with get_coverage() (it returns a real, so print
    //       it with %0.1f), print it in the summary, and make anything below
    //       100% a coverage hole, replacing the part (d) counter checks.
    //   (h) Prove it works: temporarily remove the 80/20 phase. Coverage of
    //       the "full" bins should drop below 100% and the run should FAIL.
    //   Optional: a coverpoint for "reset while the FIFO holds data". Your
    //   reset only happens once, at the start, so it will be a hole until
    //   you add a reset partway through a run.

    // TODO 7: Constrained random stimulus
    //   Replace the $urandom lines in run_phase with a class whose fields
    //   are randomized under constraints.
    //   (a) Declare a class (it can go inside this module, above the tasks).
    //       Look up: class ... endclass, rand, function new().
    //   (b) Fields: rand wr_en, rand rd_en, rand data (WIDTH bits). Plus two
    //       plain (non-rand) int fields for the write and read percentages,
    //       so each phase can still set its own odds.
    //   (c) Constraints: look up constraint and dist. A dist gives each value
    //       a weight, and the weights can be your percentage fields. Also
    //       look up the difference between := and :/ in a dist.
    //   (d) Create ONE object (new) at the start, not one per cycle. Each
    //       cycle, call .randomize() and CHECK its return value: it returns
    //       0 if the constraints can't be met, and then the fields keep their
    //       old values without any error. Then copy the fields to wr_en,
    //       rd_en and din.
    //   (e) Bias the data towards corner values: all zeros and all ones
    //       catch stuck or swapped data bits that random values rarely show.
    //       Hint: one extra rand field that picks "zero / ones / random",
    //       and constraints that use it (look up the -> operator in
    //       constraints).
    //   (f) Look up randomize() with { ... } (inline constraints): a way to
    //       add a constraint for one call only, without changing the class.
    //   (g) Check it: the run should still PASS at every depth, with 100%
    //       coverage from TODO 6. -sv_seed still controls the random values.
    //   Optional: randomize the phases themselves (random odds and random
    //   lengths per burst) with std::randomize(...) with { ... }.

endmodule
