`timescale 1ns/1ps

// psram_pair -- both APS6404L chips in lockstep as one 16-bit, 16 MB memory.
//
// Each chip holds one byte lane: chip 1 = data[15:8] (even byte address on a 68000 bus),
// chip 2 = data[7:0]. A 16-bit access costs what a byte access costs on one chip; each
// extra word of a burst adds 2 clocks.
//
//   len   read                          write
//   0     1 word at addr                1 word at addr, byte lanes from be
//   1     2 words at {addr[22:1],1'b0}  2 words, all lanes (din = first word in [31:16])
//   2     4 words at {addr[22:2],2'b00} not supported: does nothing
//
// Requests: put rd or we high while `ready` is high; they are edge-detected, so release
// them before the next one. addr/len/be/din are sampled with the strobe.
// Read data: qvalid pulses once per word, with the word on q and its index on qidx
// (combinational; register it). The words come in address order from the aligned start,
// so a client that wants another order must rotate them. `ready` returns later, when
// both chips can take the next request.
//
// Calibration (psram_cal3, CHIPS=2) drives the two chips separately through the cal_*
// ports while cal_busy is high.

// CE# high time: 3 clocks at least, so clk <= 166 MHz (the chip's limit is 144).

module psram_pair #(
    parameter integer LEAN         = 2,
    parameter integer PWRUP_CYCLES = 40000,
    parameter integer RST_CYCLES   = 4000,
    parameter integer MID_CYCLES   = 100
) (
    input  wire        clk,
    input  wire        clk_cap,
    input  wire        init,                 // high until the PLL is locked
    input  wire  [2:0] cap_sel,

    input  wire        rd,
    input  wire        we,
    input  wire  [1:0] len,
    input  wire [22:0] addr,                 // word address
    input  wire  [1:0] be,                   // write lanes: [1] = data[15:8]
    input  wire [31:0] din,                  // len 0: the word in [31:16]
    output wire        ready,
    output wire [15:0] q,
    output wire        qvalid,
    output wire  [1:0] qidx,

    input  wire        cal_busy,
    input  wire [22:0] cal_addr,
    input  wire  [1:0] cal_wtbt,
    input  wire [15:0] cal_din,
    input  wire        cal_rd1, cal_we1, cal_rd2, cal_we2,
    output wire        cal_ready1, cal_ready2,
    output wire [15:0] cal_dout1, cal_dout2,

    output wire        ce1_n,
    output wire  [3:0] sio1_out, sio1_oe,
    input  wire  [3:0] sio1_in,
    output wire        ce2_n,
    output wire  [3:0] sio2_out, sio2_oe,
    input  wire  [3:0] sio2_in
);

    wire        two  = (len == 2'd1);
    wire        four = (len == 2'd2);
    wire        wr   = we & ~four;
    wire [1:0]  lane = two ? 2'b11 : be;
    wire [1:0]  wtbt = two ? 2'b11 : 2'b00;  // two bytes per chip, or one at addr
    wire        r1, r2, v1, v2;

    // CE# must stay high >= 18 ns between frames. A read's drain covers it; after a write
    // psram.sv is ready after 2 clocks (14.1 ns at 142 MHz), so wait one more.
    wire both = r1 & r2;
    reg  both_q = 1'b0, wr_last = 1'b0;
    always @(posedge clk) begin
        both_q <= both;
        if (ready & (rd | wr)) wr_last <= ~rd;
    end
    assign ready  = both & (both_q | ~wr_last) & ~cal_busy;
    assign qvalid = v1 & v2 & ~cal_busy;
    assign cal_ready1 = r1;
    assign cal_ready2 = r2;

    psram #(.LEAN(LEAN), .BURST(1), .PWRUP_CYCLES(PWRUP_CYCLES), .RST_CYCLES(RST_CYCLES), .MID_CYCLES(MID_CYCLES)) psram1 (
        .clk(clk), .reset(init), .init(init), .clk_cap(clk_cap), .cap_sel(cap_sel),
        .ce_n(ce1_n), .sio_out(sio1_out), .sio_oe(sio1_oe), .sio_in(sio1_in),
        .addr(cal_busy ? cal_addr : addr),
        .wtbt(cal_busy ? cal_wtbt : wtbt),
        .rd  (cal_busy ? cal_rd1  : rd),
        .rd4 (~cal_busy & four),
        .we  (cal_busy ? cal_we1  : wr & lane[1]),
        .din (cal_busy ? cal_din  : {din[15:8], din[31:24]}),    // first byte in [7:0]
        .dout(cal_dout1), .ready(r1), .qvalid(v1), .qbyte(q[15:8]), .qidx(qidx)
    );

    psram #(.LEAN(LEAN), .BURST(1), .PWRUP_CYCLES(PWRUP_CYCLES), .RST_CYCLES(RST_CYCLES), .MID_CYCLES(MID_CYCLES)) psram2 (
        .clk(clk), .reset(init), .init(init), .clk_cap(clk_cap), .cap_sel(cap_sel),
        .ce_n(ce2_n), .sio_out(sio2_out), .sio_oe(sio2_oe), .sio_in(sio2_in),
        .addr(cal_busy ? cal_addr : addr),
        .wtbt(cal_busy ? cal_wtbt : wtbt),
        .rd  (cal_busy ? cal_rd2  : rd),
        .rd4 (~cal_busy & four),
        .we  (cal_busy ? cal_we2  : wr & lane[0]),
        .din (cal_busy ? cal_din  : {din[7:0], din[23:16]}),
        .dout(cal_dout2), .ready(r2), .qvalid(v2), .qbyte(q[7:0]), .qidx()
    );

endmodule
