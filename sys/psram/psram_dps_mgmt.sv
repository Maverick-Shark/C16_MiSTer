`timescale 1ns/1ps

// psram_dps_mgmt -- psram_dps replacement that steps the capture clock phase
// through the Avalon-MM port of the PLL reconfiguration core (pll_cfg)
// instead of the PLL's own phase_en/updn/cntsel ports. MemTest needs a
// reconfigurable PLL (to sweep the PSRAM clock), and that PLL reaches its
// dynamic phase shift only through the reconfiguration core.
//
// The fabric side is identical to psram_dps (toggle handshake, any domain):
//   fabric: set req_up, wait >= 2 fabric clocks, toggle req_tgl
//   here  : 2-FF synchronise req_tgl, do ONE phase step, toggle done_tgl
//
// One step = one DPS register write (1 shift of the selected counter, 1/8 of
// the VCO period) followed by a START write. Each Avalon write is held until
// mgmt_waitrequest is low; the core keeps waitrequest high while the shift is
// in progress, so the START write completes only when the step is done.
// If a write is not accepted within TMO clocks, `err` is set (sticky) and the
// step is reported as finished so the caller never hangs.

module psram_dps_mgmt #(
	parameter [4:0]   CNTSEL = 5'd1,      // physical C counter of the capture clock
	parameter integer DIR_UP = 1,         // updn value that means "later phase"
	// 0: a later phase is one up step. N: it is N-1 down steps, N = steps per output
	// period (2*S). On the board (Dec 26 2026, phase_probe) down steps are exact with
	// this PLL, 32 per period, but up steps do not advance the phase.
	parameter integer PERIOD_STEPS = 0,
	parameter integer TMO    = 65535
) (
	input  wire        clk,               // mgmt_clk
	input  wire        rst_n,             // any domain; synchronised here

	// fabric-side handshake
	input  wire        req_tgl,
	input  wire        req_up,
	output reg         done_tgl,
	output reg         err,

	// Avalon-MM master to pll_cfg
	output reg         mgmt_write,
	output reg  [5:0]  mgmt_address,
	output reg  [31:0] mgmt_writedata,
	input  wire        mgmt_waitrequest,
	output wire        busy               // 1 while a step is in progress
);

	reg rs0 = 1'b0, rs1 = 1'b0;
	always @(posedge clk or negedge rst_n) begin
		if (!rst_n) begin rs0 <= 1'b0; rs1 <= 1'b0; end
		else        begin rs0 <= 1'b1; rs1 <= rs0; end
	end

	reg [1:0]  rq   = 2'b00;
	reg [1:0]  uq   = 2'b00;
	reg        seen = 1'b0;
	reg [2:0]  st   = 3'd0;
	reg [15:0] tmo  = 16'd0;

	localparam [2:0] D_IDLE = 3'd0, D_MODE = 3'd1, D_DPS = 3'd2, D_START = 3'd3, D_GAP = 3'd4;

	assign busy = (st != D_IDLE);

	always @(posedge clk) begin
		rq <= {rq[0], req_tgl};
		uq <= {uq[0], req_up};

		if (!rs1) begin
			st <= D_IDLE; seen <= 1'b0; done_tgl <= 1'b0; err <= 1'b0;
			mgmt_write <= 1'b0; tmo <= 16'd0;
		end else begin
			case (st)
				D_IDLE: if (rq[1] != seen) begin
					seen           <= rq[1];
					mgmt_write     <= 1'b1;
					mgmt_address   <= 6'd0;            // mode: waitrequest mode
					mgmt_writedata <= 32'd0;
					tmo            <= 16'd0;
					st             <= D_MODE;
				end

				D_MODE, D_DPS, D_START: begin
					if (!mgmt_waitrequest) begin
						tmo <= 16'd0;
						case (st)
							D_MODE: begin
								mgmt_address   <= 6'd6;    // DPS: [15:0] shifts, [20:16] counter, [21] up/down
								mgmt_writedata <= (uq[1] && PERIOD_STEPS != 0) ?
								                  {10'd0, ~DIR_UP[0], CNTSEL, 16'(PERIOD_STEPS - 1)} :
								                  {10'd0, (uq[1] ? DIR_UP[0] : ~DIR_UP[0]), CNTSEL, 16'd1};
								st             <= D_DPS;
							end
							D_DPS: begin
								mgmt_address   <= 6'd2;    // START
								mgmt_writedata <= 32'd0;
								st             <= D_START;
							end
							default: begin
								mgmt_write <= 1'b0;
								st         <= D_GAP;
							end
						endcase
					end else if (tmo == TMO[15:0]) begin
						err        <= 1'b1;
						mgmt_write <= 1'b0;
						st         <= D_GAP;
					end else tmo <= tmo + 16'd1;
				end

				// let the shift settle, then report
				D_GAP: begin
					if (tmo[5]) begin
						done_tgl <= ~done_tgl;
						st       <= D_IDLE;
					end else if (!mgmt_waitrequest) tmo <= tmo + 16'd1;
				end

				default: st <= D_IDLE;
			endcase
		end
	end

endmodule
