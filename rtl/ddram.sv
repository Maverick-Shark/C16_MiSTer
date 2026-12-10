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

	input  [27:0] addr,        // 256MB at the end of 1GB
	output  [7:0] dout,        // data output to cpu
	input   [7:0] din,         // data input from cpu
	input         we,          // cpu requests write
	input         rd,          // cpu requests read
	output        ready        // dout is valid. Ready to accept new read/write.
);

assign DDRAM_BURSTCNT = 1;
assign DDRAM_BE       = (8'd1<<ram_address[2:0]) | {8{ram_read}};
`ifdef MISTER_CHAMELEON96
// Ch96: reserved 32 MiB TAP window, physical 0x1A000000..0x1BFFFFFF.
// Requires the distribution DTB reserving 0x10000000..0x1FFFFFFF.
assign DDRAM_ADDR     = {7'b0001101, ram_address[24:3]};
`else
assign DDRAM_ADDR     = {4'b0011, ram_address[27:3]}; // RAM at 0x30000000
`endif
assign DDRAM_RD       = ram_read;
assign DDRAM_DIN      = ram_cache;
assign DDRAM_WE       = ram_write;

assign dout = ram_q;
assign ready = ~busy;

reg  [7:0] ram_q = 0;
reg [27:0] ram_address = 0;
reg        ram_read = 0;
reg [63:0] ram_cache = 0;
reg        ram_write = 0;
reg  [7:0] cached = 0;
reg        busy = 0;
reg        read_wait = 0;
reg        discard_read = 0;
reg        old_rd = 0, old_we = 0;

// One outstanding command. The core's rd/we strobes may arrive while
// waitrequest is already high. Latch them in idle, then keep the Avalon
// command and all associated signals stable until the slave accepts it.
// readdatavalid is independent of waitrequest.
always @(posedge DDRAM_CLK)
begin
	old_rd <= rd;
	old_we <= we;

	if(ram_write) begin
		if(!DDRAM_BUSY) begin
			ram_write <= 0;
			busy <= 0;
		end
	end
	else if(ram_read) begin
		if(!DDRAM_BUSY) begin
			ram_read <= 0;
			if(DDRAM_DOUT_READY) begin
				if(!reset && !discard_read) begin
					ram_q <= DDRAM_DOUT[{ram_address[2:0],3'b000} +:8];
					ram_cache <= DDRAM_DOUT;
					cached <= 8'hFF;
				end
				busy <= 0;
			end
			else read_wait <= 1;
		end
	end
	else if(read_wait) begin
		if(DDRAM_DOUT_READY) begin
			if(!reset && !discard_read) begin
				ram_q <= DDRAM_DOUT[{ram_address[2:0],3'b000} +:8];
				ram_cache <= DDRAM_DOUT;
				cached <= 8'hFF;
			end
			read_wait <= 0;
			busy <= 0;
		end
	end
	else begin
		busy <= 0;
		discard_read <= 0;
		if(!reset && !busy) begin
			if(!old_we && we) begin
				ram_cache[{addr[2:0],3'b000} +:8] <= din;
				ram_address <= addr;
				ram_write <= 1;
				busy <= 1;
				cached <= ((ram_address[27:3] == addr[27:3]) ? cached : 8'h00) | (8'd1 << addr[2:0]);
			end
			else if(!old_rd && rd) begin
				if((ram_address[27:3] == addr[27:3]) && (cached & (8'd1 << addr[2:0]))) begin
					ram_q <= ram_cache[{addr[2:0],3'b000} +:8];
				end
				else begin
					ram_address <= addr;
					ram_read <= 1;
					cached <= 0;
				end
				busy <= 1;
			end
		end
	end

	// Do not abort an accepted Avalon command at a soft core reset.
	// Invalidate cached contents and ignore its eventual read result.
	if(reset) begin
		cached <= 0;
		discard_read <= 1;
	end
end

endmodule
