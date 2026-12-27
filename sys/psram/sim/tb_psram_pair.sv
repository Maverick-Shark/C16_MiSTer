`timescale 1ns/1ps
// psram_pair (lockstep) + psram_cal3 on two chip models: calibration, then random reads
// and writes of every length against a reference memory, with the strobe-to-data
// latency and the busy time of each kind.
//   -DD_FWD=ns -DD_BACK=ns  pad delays (they move the calibrated C)
//   -DSKEW2=ns              extra return delay of chip 2
//   -DT_NS=ns               clock period (default 141.876 MHz)
//   -DSTART_QPI             chips left in QPI mode by the previous core
`ifndef D_FWD
`define D_FWD 0.4
`endif
`ifndef D_BACK
`define D_BACK 0.4
`endif
`ifndef SKEW2
`define SKEW2 0.0
`endif
`ifndef T_NS
`define T_NS 7.0484184
`endif
`ifdef START_QPI
`define SQ 1
`else
`define SQ 0
`endif

module pads #(parameter real BACK = 0.4) (
	input wire sclk, ce_n, input wire [3:0] o, oe, output reg [3:0] i = 0);
	reg sd = 0, cd = 1; reg [3:0] od = 0, oed = 0;
	always @(sclk) sd <= #(`D_FWD) sclk;
	always @(ce_n) cd <= #(`D_FWD + 0.3) ce_n;
	always @(o)    od <= #(`D_FWD + 0.3) o;
	always @(oe)  oed <= #(`D_FWD + 0.3) oe;
	tri0 [3:0] sio;
	assign sio = (oed != 0) ? od : 4'bzzzz;
	always @(sio) i <= #(BACK) sio;
	aps6404l_model #(.DEPTH(1 << 16), .TACLK_NS(3.5), .TOH_NS(0.0), .WAIT_EB(5), .START_QPI(`SQ)) mem (.sclk(sd), .ce_n(cd), .sio(sio));
	// shortest CE# high, longest CE# low, SCLK edges in the last frame
	realtime tr = 0, tf = 0, cph = 1e9, cem = 0;
	always @(posedge cd) begin tr = $realtime; if (tf > 0 && tr - tf > cem) cem = tr - tf; end
	always @(negedge cd) begin tf = $realtime; if (tr > 0 && tf - tr < cph) cph = tf - tr; end
endmodule

module tb_psram_pair;
	localparam integer AW = 12;              // 4096 words tested
	reg clk = 0; always #(`T_NS/2) clk = ~clk;
	reg clk50 = 0; always #10 clk50 = ~clk50;
	real phi = 0.156 * `T_NS; reg cap = 0;
	always @(clk) cap <= #(phi) clk;
	wire pen, upd; reg pdone = 1;
	always @(posedge pen) begin @(posedge clk50); pdone = 0; phi = phi + (upd ? 1 : -1) * `T_NS / 32; #25 pdone = 1; end

	reg init = 1, rd = 0, we = 0; reg [1:0] len = 0, be = 3; reg [22:0] addr = 0; reg [31:0] din = 0;
	wire ready, qv; wire [15:0] q; wire [1:0] qi;
	wire cb, cd, cf, r1, w1, r2, w2, y1, y2, rt, ru, dt; wire [22:0] ca; wire [1:0] cw; wire [15:0] ci, o1, o2;
	wire [2:0] cc, cstar; wire [9:0] eye, mar;
	wire c1, c2; wire [3:0] so1, se1, si1, so2, se2, si2;

	psram_pair #(.PWRUP_CYCLES(2000), .RST_CYCLES(400), .MID_CYCLES(20)) dut (
		.clk(clk), .clk_cap(cap), .init(init), .cap_sel(cc),
		.rd(rd), .we(we), .len(len), .addr(addr), .be(be), .din(din), .ready(ready), .q(q), .qvalid(qv), .qidx(qi),
		.cal_busy(cb), .cal_addr(ca), .cal_wtbt(cw), .cal_din(ci), .cal_rd1(r1), .cal_we1(w1), .cal_rd2(r2), .cal_we2(w2),
		.cal_ready1(y1), .cal_ready2(y2), .cal_dout1(o1), .cal_dout2(o2),
		.ce1_n(c1), .sio1_out(so1), .sio1_oe(se1), .sio1_in(si1), .ce2_n(c2), .sio2_out(so2), .sio2_oe(se2), .sio2_in(si2));
	psram_cal3 #(.BASE_ADDR(23'h008000), .N_WORDS(4), .PASSES(1), .S(16)) cal (
		.clk(clk), .rst_n(~init), .recal(1'b0), .ready1(y1), .dout1(o1), .rd1(r1), .we1(w1), .ready2(y2), .dout2(o2), .rd2(r2), .we2(w2),
		.addr(ca), .wtbt(cw), .din(ci), .cap_c(cc), .dps_req_tgl(rt), .dps_req_up(ru), .dps_done_tgl(dt), .dps_err(1'b0), .clk_det(1'b0),
		.busy(cb), .done(cd), .fail(cf), .eye_len(eye), .len1(), .len2(), .c_star(cstar), .s_star(), .margin(mar), .det_tog(), .status());
	psram_dps dps (.scanclk(clk50), .rst_n(~init), .req_tgl(rt), .req_up(ru), .done_tgl(dt), .err(), .phase_en(pen), .updn(upd), .cntsel(), .phase_done(pdone));
	pads #(.BACK(`D_BACK))          p1 (.sclk(clk), .ce_n(c1), .o(so1), .oe(se1), .i(si1));
	pads #(.BACK(`D_BACK + `SKEW2)) p2 (.sclk(clk), .ce_n(c2), .o(so2), .oe(se2), .i(si2));

	reg [15:0] refm [0:(1<<AW)-1];
	integer bad = 0, nr = 0, nw = 0, i, k, n, cyc, x;
	integer lat [0:2][0:3], busy [0:5];      // first/last seen per word; busy per kind
	reg [15:0] got [0:3]; reg [3:0] seen;

	task op(input isrd, input [1:0] l, input [22:0] a, input [1:0] b, input [31:0] d);
		integer w; reg [22:0] base;
		begin
			while (!ready) @(negedge clk);
			rd = isrd; we = ~isrd; len = l; addr = a; be = b; din = d;
			seen = 0; cyc = 0;
			// cycle 0: the edge where the controller takes the strobe
			@(posedge clk); #0.5; rd = 0; we = 0;
			// the request may change as soon as it is taken
			len = $random; addr = $random; be = $random; din = $random;
			while (!ready) begin
				if (qv) begin
					got[qi] = q; if (seen[qi]) begin bad = bad + 1; $display("word %0d twice", qi); end
					seen[qi] = 1; if (cyc + 1 > lat[l][qi]) lat[l][qi] = cyc + 1;   // registered at the next edge
				end
				@(posedge clk); #0.5; cyc = cyc + 1;
			end
			k = isrd ? l : 3 + l; if (cyc + 1 > busy[k]) busy[k] = cyc + 1;
			w = 1 << l; base = a & ~(w - 1);
			if (isrd) begin
				nr = nr + 1;
				if (seen != (1 << w) - 1) begin bad = bad + 1; $display("%0t read len %0d: words seen %b", $time, l, seen); end
				for (i = 0; i < w; i = i + 1) if (got[i] !== refm[base + i]) begin
					bad = bad + 1; if (bad < 10) $display("%0t rd len %0d @%h word %0d: %h, expected %h", $time, l, a, i, got[i], refm[base + i]); end
			end else begin
				nw = nw + 1;
				if (seen != 0) begin bad = bad + 1; $display("qvalid on a write"); end
				if (l == 0) begin if (b[1]) refm[a][15:8] = d[31:24]; if (b[0]) refm[a][7:0] = d[23:16]; end
				else if (l == 1) begin refm[base] = d[31:16]; refm[base + 1] = d[15:0]; end
			end
		end
	endtask

	always @(posedge clk) if (!cb && (dut.v1 !== dut.v2)) begin bad = bad + 1; $display("%0t chips out of step", $time); end

	initial begin
		for (i = 0; i < 3; i = i + 1) for (k = 0; k < 4; k = k + 1) lat[i][k] = 0;
		for (k = 0; k < 6; k = k + 1) busy[k] = 0;
		repeat (20) @(posedge clk); init = 0;
		wait (cd); @(negedge clk);
		$display("calibration fail=%0d eye=%0d C=%0d margin=%0d", cf, eye, cstar, mar);
		if (cf) bad = bad + 1;
		p1.cph = 1e9; p2.cph = 1e9; p1.cem = 0; p2.cem = 0;
		for (n = 0; n < (1 << AW); n = n + 2) begin x = n; op(0, 1, x, 0, $random); end
		for (n = 0; n < 6000; n = n + 1) begin
			x = $random;
			case (x[18:16])
				0, 1:    op(1, 0, x[AW-1:0], 0, 0);
				2:       op(1, 1, x[AW-1:0], 0, 0);
				3, 4:    op(1, 2, x[AW-1:0], 0, 0);
				5:       op(0, 1, x[AW-1:0], $random, $random);
				default: op(0, 0, x[AW-1:0], (x[21:20] == 0) ? 2'b11 : x[21:20], $random);
			endcase
			if (x[25:24] == 0) repeat (x[29:26]) @(negedge clk);
		end
		for (n = 0; n < (1 << AW); n = n + 4) begin x = n; op(1, 2, x, 0, 0); end
		$display("strobe taken -> word registered: 16b %0d | 32b %0d %0d | 64b %0d %0d %0d %0d clk", lat[0][0], lat[1][0], lat[1][1], lat[2][0], lat[2][1], lat[2][2], lat[2][3]);
		$display("strobe taken -> next strobe: read 16b %0d 32b %0d 64b %0d | write 16b %0d 32b %0d clk", busy[0], busy[1], busy[2], busy[3], busy[4]);
		$display("CE# high min %0.1f %0.1f ns (>= 18), low max %0.0f ns (< 8000)", p1.cph, p2.cph, p1.cem);
		if (p1.cph < 18 || p2.cph < 18 || p1.cem > 8000) bad = bad + 1;
		$display("%0d reads, %0d writes. RESULT: %s", nr, nw, bad ? "FAIL" : "PASS");
		$finish;
	end
	initial #60_000_000 begin $display("RESULT: TIMEOUT"); $finish; end
endmodule
