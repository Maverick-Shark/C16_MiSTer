//
// ddram.v
//
// DE10-nano DDR3 memory interface
//
// Copyright (c) 2017 Sorgelig
//
//
// This source file is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published
// by the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version. 
//
// This source file is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of 
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the 
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License 
// along with this program.  If not, see <http://www.gnu.org/licenses/>.
//
// ------------------------------------------
//

// 8-bit version

module ddram #(
	parameter [28:0] BASE_WORD_ADDR = 29'h06000000 // Preserve MiSTer by default.
)
(
	input         reset,
	input         DDRAM_CLK,

	input         DDRAM_BUSY,
	output  [7:0] DDRAM_BURSTCNT,
	output [28:0] DDRAM_ADDR,
	input  [63:0] DDRAM_DOUT,
	input         DDRAM_DOUT_READY,
	output        DDRAM_RD,
	output [63:0] DDRAM_DIN,
	output  [7:0] DDRAM_BE,
	output        DDRAM_WE,

	input  [27:0] addr,        // 256MB at the end of 1GB
	output  [7:0] dout,        // data output to cpu
	input   [7:0] din,         // data input from cpu
	input         we,          // cpu requests write
	input         rd,          // cpu requests read
	output        ready        // dout is valid. Ready to accept new read/write.
);

localparam [1:0] IDLE = 0, WRITE_REQ = 1, READ_REQ = 2, READ_WAIT = 3;
reg [1:0] state = IDLE;
reg [7:0] ram_q = 0;
reg [27:0] ram_address = 0;
reg [63:0] ram_cache = 0;
reg [7:0] cached = 0;
reg discard_read = 0;

assign DDRAM_BURSTCNT = 8'd1;
assign DDRAM_BE       = (state == READ_REQ) ? 8'hFF : (8'd1 << ram_address[2:0]);
assign DDRAM_ADDR     = BASE_WORD_ADDR + {4'b0000, ram_address[27:3]};
assign DDRAM_RD       = (state == READ_REQ);
assign DDRAM_DIN      = ram_cache;
assign DDRAM_WE       = (state == WRITE_REQ);
assign dout           = ram_q;
assign ready          = (state == IDLE) && !reset;

// Requests are one-clock strobes while ready. Hold command until accepted;
// response validity is independent of waitrequest. Soft reset drains the
// external transaction and invalidates the cache, not the DDR controller.
always @(posedge DDRAM_CLK) begin
	case(state)
		IDLE: begin
			discard_read <= 0;
			if(!reset) begin
				if(we) begin
					ram_cache[{addr[2:0],3'b000} +:8] <= din;
					ram_address <= addr;
					cached <= ((ram_address[27:3] == addr[27:3]) ? cached : 8'h00) | (8'd1 << addr[2:0]);
					state <= WRITE_REQ;
				end
				else if(rd) begin
					if((ram_address[27:3] == addr[27:3]) && (cached & (8'd1 << addr[2:0]))) begin
						ram_q <= ram_cache[{addr[2:0],3'b000} +:8];
					end
					else begin
						ram_address <= addr;
						cached <= 0;
						state <= READ_REQ;
					end
				end
			end
		end
		WRITE_REQ: if(!DDRAM_BUSY) state <= IDLE;
		READ_REQ: if(!DDRAM_BUSY) begin
			if(DDRAM_DOUT_READY) begin
				if(!reset && !discard_read) begin
					ram_q <= DDRAM_DOUT[{ram_address[2:0],3'b000} +:8];
					ram_cache <= DDRAM_DOUT;
					cached <= 8'hFF;
				end
				state <= IDLE;
			end
			else state <= READ_WAIT;
		end
		READ_WAIT: if(DDRAM_DOUT_READY) begin
			if(!reset && !discard_read) begin
				ram_q <= DDRAM_DOUT[{ram_address[2:0],3'b000} +:8];
				ram_cache <= DDRAM_DOUT;
				cached <= 8'hFF;
			end
			state <= IDLE;
		end
	endcase
	if(reset) begin
		cached <= 0;
		discard_read <= 1;
	end
end

endmodule
