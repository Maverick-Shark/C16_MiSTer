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

module ddram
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

	input  [27:0] addr,        // byte offset in the board-specific DDR window
	output  [7:0] dout,        // data output to cpu
	input   [7:0] din,         // data input from cpu
	input         we,          // cpu requests write
	input         rd,          // cpu requests read
	output        ready        // dout is valid. Ready to accept new read/write.
);

// A byte request is a one-clock pulse while ready. Only one Avalon
// transaction can be outstanding. Keep its address/data until accepted.
localparam [1:0] IDLE = 0, WRITE_CMD = 1, READ_CMD = 2, READ_DATA = 3;
reg [1:0] state = IDLE;
reg [27:0] ram_address;
reg [7:0] write_byte, read_byte;
reg [63:0] cache_line;
reg cache_valid = 0;
reg discard_read;

assign DDRAM_BURSTCNT = 8'd1;
assign DDRAM_BE       = DDRAM_RD ? 8'hff : (8'b1 << ram_address[2:0]);
`ifdef MISTER_CHAMELEON96
// 32 MiB at 0x1A000000 in the Ch96 distribution's reserved DDR3L region.
// F2SDRAM addresses 64-bit words. Bits 2:0 select the byte lane.
assign DDRAM_ADDR     = {7'b0001101, ram_address[24:3]};
`else
assign DDRAM_ADDR     = {4'b0011, ram_address[27:3]}; // RAM at 0x30000000
`endif
assign DDRAM_RD       = (state == READ_CMD);
assign DDRAM_WE       = (state == WRITE_CMD);
assign DDRAM_DIN      = {8{write_byte}};
assign ready          = (state == IDLE) && !reset;
assign dout           = read_byte;

wire read_accepted = DDRAM_RD && !DDRAM_BUSY;
wire read_returned = DDRAM_DOUT_READY && (read_accepted || state == READ_DATA);

always @(posedge DDRAM_CLK) begin
	if(ready && (we || rd)) begin
		ram_address <= addr;
		discard_read <= 0;
		if(we) begin
			write_byte <= din;
			cache_valid <= 0;
			state <= WRITE_CMD;
		end
		else if(cache_valid && ram_address[27:3] == addr[27:3]) begin
			read_byte <= cache_line[{addr[2:0], 3'b000} +: 8];
		end
		else begin
			cache_valid <= 0;
			state <= READ_CMD;
		end
	end

	if(DDRAM_WE && !DDRAM_BUSY) state <= IDLE;
	if(read_accepted) state <= READ_DATA;
	if(read_returned) begin
		read_byte <= DDRAM_DOUT[{ram_address[2:0], 3'b000} +: 8];
		cache_line <= DDRAM_DOUT;
		cache_valid <= !discard_read;
		state <= IDLE;
	end

	// Drain in-flight commands across a core reset before reusing the port.
	if(reset) begin
		discard_read <= 1;
		cache_valid <= 0;
	end
end

endmodule
