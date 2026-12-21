module tb_fifo;
    localparam WIDTH = 8, DEPTH = 16;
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

    initial begin
        // TODO 1: reset for a few cycles, then release
        rst = 1;
        wr_en = 0;
        rd_en = 0;
        din = 0;
        repeat (3) @(posedge clk);
        repeat (1) @(negedge clk);
        rst = 0;

        // TODO 2: loop for N cycles. Each cycle:
        repeat (1000) begin
            @(negedge clk);
            //   - count full and empty hits
            if (model_full) full_hits++;
            if (model_empty) empty_hits++;
            //   - count cycles where both operations accepted
            if (write_accept && read_accept) both_ops++;
            //   - pick wr_en and rd_en randomly
            wr_en = $urandom_range(0, 99) < 50;
            rd_en = $urandom_range(0, 99) < 50;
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

        // TODO 3: print a summary and $finish
        @(posedge clk);
        check_dout ();
        $display("==================================================");
        if (errors == 0 && checks > 0) $display("PASS: %0d reads checked, 0 errors", checks);
        else $display("FAIL: %0d reads checked, %0d errors", checks, errors);

        $display("Coverage: %0d full hits, %0d empty hits, %0d both_ops", full_hits, empty_hits, both_ops);
        $display("==================================================");
        $finish;
    end

    // TODO 4: assertions, checked every clock cycle:
    //   - full  matches (model.size() == DEPTH)
    //   - empty matches (model.size() == 0)
    //   - full and empty are never both high

endmodule
