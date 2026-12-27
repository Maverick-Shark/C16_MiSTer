`timescale 1ns/1ps

// phase_probe -- measures the PLL dynamic phase shift on the board, before calibration.
//
// clk_det is clk_ram sampled by clk_cap: a DC level at a fixed phase, 1 while clk_cap is
// in the first half period after a clk_ram edge. Its 0->1 change is one fixed phase (the
// "edge"), so counting steps between edges gives step size and direction:
//   n_up    steps up for one whole period                      (expected 2*S = 32)
//   n_turn  from the edge + 4, steps down until it is crossed  (expected 4..5; more
//           means a down step does not undo an up step)
//   n_down  steps down for one whole period                    (expected 32)
//   n_back  steps up to cross the edge again                   (expected 1..2)
//   n_sw1   from the edge + 4, PAL/NTSC switch, then as n_turn (expected 4..5)
//   n_sw2   the same for the switch back
// 8'hFF = edge not found in LIMIT steps. The PLL is reset before (known origin) and
// after (the calibration then starts from the origin whatever the steps did).

module phase_probe #(
	parameter integer LIMIT  = 100,
	parameter integer SETTLE = 50000             // 1 ms after lock, at 50 MHz
) (
	input  wire       clk,
	input  wire       rst,
	input  wire       start,                     // rising edge: run again (runs once by itself)
	input  wire       locked,
	input  wire       det,                       // clk_det (asynchronous)

	output reg        active = 1'b1,             // owns the phase stepper; hold the PSRAMs in init
	output reg        pll_reset = 1'b0,
	output reg        req_tgl = 1'b0,
	output reg        req_up = 1'b1,
	input  wire       done_tgl,

	output reg        sw_req = 1'b0,             // ask std_switch for the other standard
	input  wire       sw_ack,                    // that standard is set and the port is free

	output reg  [7:0] n_up = 0, n_turn = 0, n_down = 0, n_back = 0, n_sw1 = 0, n_sw2 = 0
);

	localparam [3:0] P_RST0 = 0, P_LOCK0 = 1, P_RUN = 2, P_STEP = 3, P_WAIT = 4, P_SAMP = 5,
	                 P_SW = 6, P_RST1 = 7, P_LOCK1 = 8, P_OFF = 9;
	reg  [3:0] st = P_RST0;
	reg  [3:0] phase = 0;
	reg [16:0] t = 0;
	reg  [7:0] n = 0;
	reg  [9:0] ones = 0;
	reg        lvl = 0, old = 0;
	reg  [2:0] dd = 0, ds = 0, lk = 0, sa = 0;
	reg        seen = 0, start_q = 0;

	wire rise = lvl & ~old, fall = ~lvl & old;
	wire over = (n == LIMIT);

	always @(posedge clk) begin
		dd <= {dd[1:0], done_tgl};
		ds <= {ds[1:0], det};
		lk <= {lk[1:0], locked};
		sa <= {sa[1:0], sw_ack};
		start_q <= start;

		if (rst) begin
			st <= P_RST0; t <= 0; active <= 1; pll_reset <= 0; sw_req <= 0;
		end else case (st)
			P_RST0: begin
				active <= 1; pll_reset <= 1; sw_req <= 0; req_tgl <= 0; seen <= 0; phase <= 0; n <= 0;
				t <= t + 1'd1;
				if (t == 1000) begin t <= 0; pll_reset <= 0; st <= P_LOCK0; end
			end
			P_LOCK0:                                  // stable lock for SETTLE clocks
				if (!lk[2]) t <= 0;
				else if (t == SETTLE) begin t <= 0; ones <= 0; st <= P_SAMP; end
				else t <= t + 1'd1;

			P_STEP: begin                             // req_up was set one clock before
				req_tgl <= ~req_tgl;
				st <= P_WAIT;
			end
			P_WAIT: if (dd[2] != seen) begin
				seen <= dd[2]; n <= n + 1'd1; t <= 0; ones <= 0; st <= P_SAMP;
			end
			P_SAMP: begin                             // settle 64, then 512 samples with hysteresis:
				// a level counts only at 7/8 agreement, so jitter at an edge cannot add edges
				t <= t + 1'd1;
				if (t >= 64) ones <= ones + ds[2];
				if (t == 64 + 511) begin t <= 0; old <= lvl; lvl <= (ones >= 448) ? 1'b1 : (ones <= 64) ? 1'b0 : lvl; st <= P_RUN; end
			end

			P_RUN: begin
				st <= P_STEP;
				case (phase)
					0: begin req_up <= 1; if (n != 0 && rise || over) begin n <= 0; phase <= 1; end end
					1: begin req_up <= 1; if (n != 0 && rise || over) begin n_up <= over ? 8'hFF : n; n <= 0; phase <= 2; end end
					2: if (n == 4) begin req_up <= 0; n <= 0; phase <= 3; end
					3: if (fall || over) begin n_turn <= over ? 8'hFF : n; n <= 0; phase <= 4; end
					4: if (n != 0 && fall || over) begin n_down <= over ? 8'hFF : n; n <= 0; req_up <= 1; phase <= 5; end
					5: if (rise || over) begin n_back <= over ? 8'hFF : n; n <= 0; phase <= 6; end
					6: if (n == 4) begin n <= 0; sw_req <= 1; st <= P_SW; end
					7: if (fall || over) begin n_sw1 <= over ? 8'hFF : n; n <= 0; req_up <= 1; phase <= 8; end
					8: if (rise || over) begin n <= 0; phase <= 9; end
					9: if (n == 4) begin n <= 0; sw_req <= 0; st <= P_SW; end
					default: if (fall || over) begin n_sw2 <= over ? 8'hFF : n; t <= 0; st <= P_RST1; end
				endcase
			end
			P_SW: if (sa[2] == sw_req) begin
				t <= t + 1'd1;
				if (t == SETTLE) begin
					t <= 0; ones <= 0; req_up <= 0; phase <= sw_req ? 4'd7 : 4'd10;
					st <= P_SAMP;                       // new level at the same phase
				end
			end

			P_RST1: begin
				// the stepper is reset with the PLL: request line back to 0, or it would step once
				pll_reset <= 1; req_tgl <= 0; t <= t + 1'd1;
				if (t == 1000) begin t <= 0; pll_reset <= 0; st <= P_LOCK1; end
			end
			P_LOCK1:
				if (!lk[2]) t <= 0;
				else if (t == SETTLE) begin t <= 0; active <= 0; st <= P_OFF; end
				else t <= t + 1'd1;
			default: if (start & ~start_q) begin t <= 0; st <= P_RST0; end
		endcase
	end
endmodule
