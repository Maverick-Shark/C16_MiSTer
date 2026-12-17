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

`ifdef MISTER_CHAMELEON96
// ram1 is word-addressed. Only the low 25 byte-address bits come from
// the tape. A single-beat access cannot prefetch beyond 0x11FFFFFF.
localparam [31:0] TAP_BASE = 32'h10000000;
localparam [1:0] IDLE = 0, WRITE = 1, READ = 2, RESPONSE = 3;
reg [1:0] state = IDLE;
reg [24:0] offset;
reg [7:0] write_byte, read_byte;
reg [63:0] cache;
reg valid = 0, discard = 0;

assign DDRAM_ADDR     = {TAP_BASE[31:25], offset[24:3]};
assign DDRAM_BURSTCNT = 8'd1;
assign DDRAM_RD       = state == READ;
assign DDRAM_WE       = state == WRITE;
assign DDRAM_BE       = DDRAM_WE ? (8'd1 << offset[2:0]) : 8'hff;
assign DDRAM_DIN      = {8{write_byte}};
assign ready          = state == IDLE && !reset;
assign dout           = read_byte;

always @(posedge DDRAM_CLK) begin
	// A core reset cancels the caller, but the port must finish any
	// outstanding Avalon transaction before accepting a new one.
	if (reset) begin
		valid <= 0;
		discard <= 1;
	end

	case (state)
		IDLE: if (!reset && (we || rd)) begin
			discard <= 0;
			offset <= addr[24:0];
			if (we) begin
				write_byte <= din;
				valid <= 0;
				state <= WRITE;
			end else if (valid && offset[24:3] == addr[24:3]) begin
				read_byte <= cache[{addr[2:0], 3'b000} +: 8];
			end else begin
				valid <= 0;
				state <= READ;
			end
		end
		WRITE: if (!DDRAM_BUSY) state <= IDLE;
		READ:  if (!DDRAM_BUSY) state <= RESPONSE;
		RESPONSE: ; // read data may return while the command port is busy
	endcase

	if (DDRAM_DOUT_READY && (state == RESPONSE || (state == READ && !DDRAM_BUSY))) begin
		cache <= DDRAM_DOUT;
		read_byte <= DDRAM_DOUT[{offset[2:0], 3'b000} +: 8];
		valid <= !reset && !discard;
		state <= IDLE;
	end
end
`else
assign DDRAM_BURSTCNT = 1;
assign DDRAM_BE       = (8'd1<<ram_address[2:0]) | {8{ram_read}};
assign DDRAM_ADDR     = {4'b0011, ram_address[27:3]}; // RAM at 0x30000000
assign DDRAM_RD       = ram_read;
assign DDRAM_DIN      = ram_cache;
assign DDRAM_WE       = ram_write;

assign dout = ram_q;
assign ready = ~busy;

reg  [7:0] ram_q;
reg [27:0] ram_address;
reg        ram_read;
reg [63:0] ram_cache;
reg        ram_write;
reg  [7:0] cached;
reg        busy;


always @(posedge DDRAM_CLK)
begin
	reg old_rd, old_we;
	reg old_reset;
	reg state;

	old_reset <= reset;
	if(old_reset && ~reset) begin
		busy   <= 0;
		state  <= 0;
		cached <= 0;
	end

	if(!DDRAM_BUSY)
	begin
		ram_write <= 0;
		ram_read  <= 0;
		if(state) begin
			if(DDRAM_DOUT_READY) begin
				ram_q     <= DDRAM_DOUT[{ram_address[2:0], 3'b000} +:8];
				ram_cache <= DDRAM_DOUT;
				cached    <= 8'hFF;
				state     <= 0;
				busy      <= 0;
			end
		end
		else begin
			old_rd <= rd;
			old_we <= we;
			busy   <= 0;

			if(~old_we && we) begin
				ram_cache[{addr[2:0], 3'b000} +:8] <= din;
				ram_address <= addr;
				busy        <= 1;
				ram_write 	<= 1;
				cached      <= ((ram_address[27:3] == addr[27:3]) ? cached : 8'h00) | (8'd1<<addr[2:0]);
			end
			else if(~old_rd && rd) begin
				if((ram_address[27:3] == addr[27:3]) && (cached & (8'd1<<addr[2:0]))) begin
					ram_q <= ram_cache[{addr[2:0], 3'b000} +:8];
				end
				else begin
					ram_address <= addr;
					ram_read    <= 1;
					state       <= 1;
					cached      <= 0;
				end
				busy <= 1;
			end
		end
	end
end

`endif

endmodule
