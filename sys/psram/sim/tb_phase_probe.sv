`timescale 1ns/1ps
// phase_probe + std_switch + psram_dps_mgmt on a PLL model with an 0.156 T start phase
// and 1/32 T steps. +fault=4: up steps wrap inside one VCO period, the board's
// symptom. PS=32: up done as 31 down steps. +fault=0 ideal, 1 direction ignored (always up), 2 a switch moves
// the phase by +6 steps, 3 down steps are lost.
module tb_phase_probe;
	reg clk = 0; always #10 clk = ~clk;
	integer fault = 0, phi = 5, off = 0; reg locked = 0, hold = 1;
	wire act, prst, tgl, up, done, swo, ack, recfg, ntsc, swr, dwr, dbusy; wire [5:0] sa, da; wire [31:0] sd, dd;
	wire [7:0] u, t, d, b, s1, s2, ll;
	// fault 5: clk_ram reaches clk_det as data, with a short high time (12 of 32 steps) and
	// jitter at its falling edge: the share of ones there is not monotonic (40 %, 60 %)
	integer m, share; reg det = 0;
	always @(posedge clk) begin
		m = ((phi % 32) + 32) % 32;
		if (fault == 5) share = m < 12 ? 100 : m == 12 ? 40 : m == 13 ? 60 : 0;
		else            share = m < 16 ? 100 : 0;
		det <= ($urandom % 100) < share;
	end
	integer busy = 0; wire wreq = busy != 0; reg [31:0] dps; reg isdps = 0;
	phase_probe #(.SETTLE(200)) pp (.clk(clk), .rst(hold), .start(1'b0), .locked(locked), .det(det), .active(act), .pll_reset(prst),
		.req_tgl(tgl), .req_up(up), .done_tgl(done), .sw_req(swo), .sw_ack(ack), .n_up(u), .n_turn(t), .n_down(d), .n_back(b), .n_sw1(s1), .n_sw2(s2));
	std_switch #(.PERIOD(100000), .GAP(50)) ss (.clk(clk), .rst(hold), .mode(2'd1), .run(1'b0), .port_free(~dbusy & act), .locked(locked), .probe(act), .probe_other(swo), .probe_ack(ack),
		.active(recfg), .ntsc(ntsc), .switches(), .lock_lost(ll), .mgmt_write(swr), .mgmt_address(sa), .mgmt_writedata(sd), .mgmt_waitrequest(wreq));
	parameter integer PS = 32;
	psram_dps_mgmt #(.PERIOD_STEPS(PS)) dm (.clk(clk), .rst_n(locked), .req_tgl(tgl), .req_up(up), .done_tgl(done), .err(), .mgmt_write(dwr), .mgmt_address(da), .mgmt_writedata(dd), .mgmt_waitrequest(wreq | recfg), .busy(dbusy));
	wire wr = recfg ? swr : dwr; wire [5:0] ad = recfg ? sa : da; wire [31:0] wd = recfg ? sd : dd;
	always @(posedge clk) begin
		if (prst) begin phi <= 5; locked <= 0; busy <= 0; end else if (!hold) locked <= 1;
		if (busy) busy <= busy - 1;
		if (wr && !wreq) begin
			if (ad == 6) begin dps <= wd; isdps <= 1; end
			if (ad == 7) isdps <= 0;
			if (ad == 2) begin busy <= 20;
				if (isdps) phi <= (dps[21] && fault == 4) ? ((phi & 7) == 7 ? phi - 7 : phi + 1) :   // up never leaves its VCO period
				                  phi + ((fault == 1 || dps[21]) ? 1 : fault == 3 ? 0 : -1) * dps[15:0];
				else if (fault == 2) phi <= phi + 6;
			end
		end
	end
	reg ok;
	initial begin
		if (!$value$plusargs("fault=%d", fault)) fault = 0;
		#200 hold = 0;
		wait (!act); 
		$display("fault %0d: up %0d turn %0d down %0d back %0d switch %0d %0d  end phase %0d ntsc %0d lost %0d", fault, u, t, d, b, s1, s2, phi, ntsc, ll);
		ok = (phi == 5) && !ntsc && ll == 0;
		case (fault)
			0: ok = ok && u == 32 && t == 5 && d == 32 && b == 1 && s1 == 5 && s2 == 5;
			1: ok = ok && u == 32 && t > 8 && t != 255;
			2: ok = ok && t == 5 && s1 == 11 && s2 == 11;
			3: ok = ok && u == 32 && t == 255;
			5: ok = ok && u == 32 && t == 5 && d == 32 && b == 1 && s1 == 5 && s2 == 5;
			4: ok = ok && (PS ? (u == 32 && t == 5 && d == 32 && b == 1 && s1 == 5 && s2 == 5) : (u == 255 && d == 32 && b == 255));
		endcase
		$display("RESULT: %s", ok ? "PASS" : "FAIL"); $finish;
	end
	initial #60_000_000 begin $display("RESULT: TIMEOUT phase %0d st %0d", pp.phase, pp.st); $finish; end
endmodule
