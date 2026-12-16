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
	parameter [31:0] BASE = 32'h30000000, // Physical byte address, aligned to 8 bytes
	parameter [31:0] SIZE = 32'h02000000  // Reserved byte capacity, aligned to 8 bytes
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

	input  [27:0] addr,        // byte offset, never a physical address
	output reg [7:0] dout = 0, // data output to cpu
	input   [7:0] din,         // data input from cpu
	input         we,          // cpu requests write
	input         rd,          // cpu requests read
	output        ready        // dout is valid. Ready to accept new read/write.
);

localparam [1:0] IDLE = 0, WRITE_CMD = 1, READ_CMD = 2, READ_DATA = 3;
reg [1:0] state = IDLE;
reg [27:0] request_addr = 0;
reg [7:0] request_data = 0;
reg [24:0] cache_tag = 0; // 28-bit byte offset / 8
reg [63:0] cache_data = 0;
reg cache_valid = 0;

// The C16 uses at most 32 MiB. Check the full offset and configuration;
// an out-of-range request must never produce a physical DDR command.
localparam [32:0] END_BYTE = {1'b0,BASE} + {1'b0,SIZE};
localparam CONFIG_OK = BASE[2:0] == 0 && SIZE[2:0] == 0 &&
                       SIZE != 0 && SIZE <= 32'h02000000 &&
`ifdef MISTER_CHAMELEON96
                       ((BASE >= 32'h10000000 && END_BYTE <= 33'h0_1B800000) ||
                        (BASE >= 32'h1BC00000 && END_BYTE <= 33'h0_1C000000));
`else
                       END_BYTE <= 33'h1_00000000;
`endif
wire address_ok = CONFIG_OK && ({4'b0000,addr} < SIZE);

assign DDRAM_BURSTCNT = 8'd1;
// Avalon port 1 addresses 64-bit words. Shift the base once, not the offset twice.
// The configured 32 MiB windows are aligned, so use direct concatenation.
// Keep the general word-address addition for smaller custom windows.
generate
	if (BASE[24:0] == 0 && SIZE <= 32'h02000000) begin : aligned_window
		assign DDRAM_ADDR = {BASE[31:25], request_addr[24:3]};
	end else begin : arbitrary_window
		assign DDRAM_ADDR = BASE[31:3] + {4'b0000,request_addr[27:3]};
	end
endgenerate
assign DDRAM_BE = DDRAM_WE ? (8'd1 << request_addr[2:0]) : 8'hFF;
assign DDRAM_RD = state == READ_CMD;
assign DDRAM_WE = state == WRITE_CMD;
assign DDRAM_DIN = {8{request_data}};
assign ready = state == IDLE && !reset;

always @(posedge DDRAM_CLK) begin
	// reset is the platform RESET, not a local CPU/tape reset.
	if (reset) begin
		state <= IDLE;
		cache_valid <= 0;
		request_addr <= 0;
		request_data <= 0;
		dout <= 0;
	end else begin
		case (state)
			IDLE: begin
				if (we && address_ok) begin
					request_addr <= addr;
					request_data <= din;
					cache_valid <= 0;
					state <= WRITE_CMD;
				end else if (rd && address_ok) begin
					if (cache_valid && cache_tag == addr[27:3])
						dout <= cache_data[{addr[2:0],3'b000} +:8];
					else begin
						request_addr <= addr;
						state <= READ_CMD;
					end
				end
			end
			WRITE_CMD: if (!DDRAM_BUSY) state <= IDLE;
			READ_CMD: if (!DDRAM_BUSY) state <= READ_DATA;
			READ_DATA: ;
			default: state <= IDLE;
		endcase

		// A response can arrive on the acceptance cycle or later, even
		// when waitrequest is high. Do not gate delayed data by BUSY.
		if (DDRAM_DOUT_READY && (state == READ_DATA ||
		    (state == READ_CMD && !DDRAM_BUSY))) begin
			dout <= DDRAM_DOUT[{request_addr[2:0],3'b000} +:8];
			cache_tag <= request_addr[27:3];
			cache_data <= DDRAM_DOUT;
			cache_valid <= 1;
			state <= IDLE;
		end
	end
end

endmodule
