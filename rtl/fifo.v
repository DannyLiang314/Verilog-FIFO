module fifo #(
    parameter WIDTH = 8,                // data width
    parameter DEPTH = 16                // depth of FIFO
) (
    input  wire             clk,        // clock
    input  wire             rst,        // synchronous, active-high
    input  wire             wr_en,      // write enable
    input  wire [WIDTH-1:0] din,        // data input
    input  wire             rd_en,      // read enable
    output reg  [WIDTH-1:0] dout,       // data output
    output wire             full,       // full flag
    output wire             empty       // empty flag
);

    // address width, makes sure AW is at least 1 bit wide even for DEPTH=1
    localparam AW = (DEPTH > 1) ? $clog2(DEPTH) : 1;

    reg [WIDTH-1:0] mem [0:DEPTH-1];    // memory array
    reg [AW:0] wr_ptr, rd_ptr;          // one extra bit to tell full from empty
    wire do_write = wr_en && !full;     // write when wr_en and not full
    wire do_read  = rd_en && !empty;    // read when rd_en and not empty


    //calculates next pointer value: wraps at DEPTH-1 and flips the top bit
    function [AW:0] next_ptr;          
    input [AW:0] ptr;
    begin
        if (ptr[AW-1:0] == DEPTH-1) begin
            next_ptr = {~ptr[AW], {AW{1'b0}}}; // wrap around and toggle top bit
        end else begin
            next_ptr = ptr + 1;                // increment pointer
        end
    end
    endfunction


    //         write logic:
    //         store din at mem[wr_ptr[AW-1:0]], pointer incremented by next_ptr(wr_ptr)
    always @(posedge clk) begin
        if (rst) begin
            wr_ptr <= 0;
        end else begin
            if (do_write) begin
                mem[wr_ptr[AW-1:0]] <= din;
                wr_ptr <= next_ptr(wr_ptr);
            end
        end
    end
    //         read logic:
    //         dout <= mem[rd_ptr[AW-1:0]], pointer incremented by next_ptr(rd_ptr)
    always @(posedge clk) begin
        if (rst) begin
            rd_ptr <= 0;
        end else begin
            if (do_read) begin
                dout <= mem[rd_ptr[AW-1:0]];
                rd_ptr <= next_ptr(rd_ptr);
            end
        end
    end
    //         Assign empty and full flags
    //         empty = pointers completely equal
    //         full  = top bits different, remaining bits equal
    assign empty = (wr_ptr == rd_ptr);
    assign full  = (wr_ptr[AW] != rd_ptr[AW]) && (wr_ptr[AW-1:0] == rd_ptr[AW-1:0]);
endmodule