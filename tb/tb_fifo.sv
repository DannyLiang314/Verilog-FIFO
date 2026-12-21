// Self-checking testbench for the parameterised synchronous FIFO.
//   - reference model (queue) + scoreboard on dout
//   - constrained-random stimulus in traffic phases, plus a final drain
//   - immediate and concurrent (SVA) assertions
//   - covergroup; anything below 100% coverage fails the run
// WIDTH and DEPTH can be overridden at elaboration, e.g.
//   xelab tb_fifo -generic_top "DEPTH=12"
module tb_fifo #(WIDTH = 8, DEPTH = 16);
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
    int both_ops = 0;   // cycles where a read and a write were both accepted
    bit write_accept = 0; // 1 = a write was accepted this cycle
    bit read_accept = 0; // 1 = a read was accepted this cycle
    int holes = 0;      // coverage holes / unchecked data, counted as failures
    int model_size = 0; // copy of model.size() for the covergroup

    // Stimulus for one cycle: wr_en/rd_en weighted by per-phase percentages,
    // data biased towards all-zeros and all-ones.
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

    // Compare dout with the model, one cycle after an accepted read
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

    // Functional coverage, sampled once per cycle from run_phase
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

    // Run `cycles` cycles of random traffic with the given write/read
    // percentages. drain = 1 forces read-only cycles (inline constraint).
    task automatic run_phase (int write_p, int read_p, int cycles, bit drain = 0);
        int ok = 0;
        stim.write_p = write_p;
        stim.read_p = read_p;
        repeat (cycles) begin
            // drive inputs on the falling edge
            @(negedge clk);
            if (write_accept && read_accept) both_ops++;
            if (drain) ok = stim.randomize() with { wr_en == 0; };   // drain phase: no writes
            else ok = stim.randomize();
            if (!ok) begin
                $error("randomize failed: write_p=%0d, read_p=%0d", write_p, read_p);
                errors++;
            end
            wr_en = stim.wr_en;
            rd_en = stim.rd_en;
            din = stim.data;

            // check and update the model on the rising edge
            @(posedge clk);
            check_dout ();

            // accept decisions come from the model, never from the DUT flags
            model_full = (model.size() == DEPTH);
            model_empty = (model.size() == 0);
            write_accept = wr_en && !model_full;
            read_accept = rd_en && !model_empty;

            model_size = model.size();
            cg_fifo_inst.sample();   // sample after model_full/model_empty are calculated, before push/pop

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
        // reset for a few cycles, then release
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
        run_phase (0, 100, DEPTH, 1);         // final drain: read back every word still stored

        // summary
        @(posedge clk);
        check_dout ();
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
        $display("==================================================");
        $finish;
    end

    // Immediate assertions: the DUT flags must match the model. Checked on
    // the falling edge, when the DUT and the model have both settled.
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

    // Concurrent assertions (SVA): protocol and timing rules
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

endmodule
