`timescale 1ns/1ps
// Compile with the c16_tap_buffer module extracted from C16.sv and rtl/ddram.sv.
module tb_tap_ddr;
	localparam [31:0] BASE = 32'h14000000;
	localparam [31:0] SIZE = 32'd32; // small window exercises the exact capacity boundary
	reg clk=0;
	always #5 clk=~clk;
	reg reset=1, eject=0, finished=0, no_autoplay=0, download=0, host_wr=0;
	reg [26:0] host_addr=0;
	reg [7:0] host_data=0;
	wire host_wait, restart, autoplay, loaded, mem_we, mem_rd, mem_ready, fifo_wr;
	wire [1:0] version;
	wire [24:0] mem_addr;
	wire [7:0] mem_din, mem_dout, fifo_data;
	reg fifo_full=1;
	c16_tap_buffer #(.SIZE(SIZE)) tape(.*);

	wire [7:0] burst, be;
	wire [28:0] address;
	wire [63:0] din;
	wire rd, we;
	reg [63:0] data_out=0;
	reg response=0, force_stall=0;
	integer cycle=0;
	wire busy=force_stall || response || (cycle%4!=0);
	ddram #(.BASE(BASE),.SIZE(SIZE)) bridge(
		.reset(reset),.DDRAM_CLK(clk),.DDRAM_BUSY(busy),
		.DDRAM_BURSTCNT(burst),.DDRAM_ADDR(address),.DDRAM_DOUT(data_out),
		.DDRAM_DOUT_READY(response),.DDRAM_RD(rd),.DDRAM_DIN(din),.DDRAM_BE(be),.DDRAM_WE(we),
		.addr({3'b000,mem_addr}),.dout(mem_dout),.din(mem_din),.we(mem_we),.rd(mem_rd),.ready(mem_ready));

	reg [63:0] ram[0:3];
	reg [7:0] expected[0:32];
	integer writes=0, reads=0, delay_count=0, read_index=0, i, j;
	integer fifo_count=0, starts=0;
	reg held=0;
	reg [28:0] old_address;
	reg [63:0] old_din;
	reg [7:0] old_be;
	reg old_rd, old_we;

	always @(posedge clk) begin
		cycle <= cycle+1;
		response <= 0;
		if (reset && (rd || we || host_wait)) $fatal(1,"Startup traffic");
		if (!reset && held &&
		    {address,din,be,rd,we} !== {old_address,old_din,old_be,old_rd,old_we})
			$fatal(1,"Avalon command changed during waitrequest");
		held <= !reset && (rd || we) && busy;
		old_address <= address; old_din <= din; old_be <= be; old_rd <= rd; old_we <= we;
		if ((rd || we) && !busy) begin
			if (address < BASE[31:3] || address >= BASE[31:3]+4 || burst!=1)
				$fatal(1,"DDR address/burst outside window");
			if (we) begin
				writes <= writes+1;
				for(j=0;j<8;j=j+1) if(be[j])
					ram[address-BASE[31:3]][8*j+:8] <= din[8*j+:8];
			end
			if (rd) begin
				if(delay_count!=0) $fatal(1,"Overlapping reads");
				reads <= reads+1;
				read_index <= address-BASE[31:3];
				delay_count <= 3;
			end
		end
		if(delay_count>0) begin
			delay_count <= delay_count-1;
			if(delay_count==1) begin
				data_out <= ram[read_index];
				response <= 1; // deliberately coincides with BUSY
			end
		end
		if(restart) fifo_count <= 0;
		else if(fifo_wr) begin
			if(fifo_full || fifo_count>32 || fifo_data!==expected[fifo_count])
				$fatal(1,"FIFO byte %0d wrong: %h",fifo_count,fifo_data);
			fifo_count <= fifo_count+1;
		end
		if(autoplay) starts <= starts+1;
	end

	task send_byte(input [26:0] a,input [7:0] b);
	begin
		@(negedge clk); host_addr=a; host_data=b; host_wr=1;
		@(negedge clk); host_wr=0;
		wait(!host_wait);
	end
	endtask

	initial begin
		for(i=0;i<4;i=i+1) ram[i]=0;
		repeat(4) @(negedge clk);
		reset=0;
		repeat(5) @(negedge clk);
		if(loaded || host_wait || rd || we) $fatal(1,"Not idle before TAP");
		download=1;
		for(i=0;i<32;i=i+1) begin
			expected[i]=(i==12)?8'd1:8'h80+i;
			send_byte(i,expected[i]);
		end
		expected[32]=0;
		@(negedge clk); download=0;
		wait(loaded);
		repeat(5) @(negedge clk);
		if(writes!=32 || version!=1 || starts!=1 || reads!=0 || fifo_count!=0)
			$fatal(1,"Upload/size/autoplay/backpressure");
		fifo_full=0;
		wait(fifo_count==33);
		repeat(5) @(negedge clk);
		if(reads!=4 || writes!=32 || fifo_count!=33 || !loaded)
			$fatal(1,"Cache or EOF padding failure");
		finished=1; @(negedge clk); finished=0;
		repeat(3) @(negedge clk);
		if(loaded) $fatal(1,"EOF unload failed");

		// The exact-capacity image was accepted; one extra byte rejects a new image.
		fifo_full=1; download=1;
		for(i=0;i<32;i=i+1) send_byte(i,expected[i]);
		send_byte(32,8'hFF);
		@(negedge clk); download=0;
		repeat(8) @(negedge clk);
		if(loaded || writes!=64 || host_wait) $fatal(1,"Oversized image not rejected");

		// Short image, no autoplay. End the host transfer while its final write stalls.
		no_autoplay=1; download=1;
		for(i=0;i<20;i=i+1) begin
			expected[i]=(i==12)?8'd2:8'h20+i;
			send_byte(i,expected[i]);
		end
		expected[20]=8'h55; expected[21]=0;
		@(negedge clk); force_stall=1; host_addr=20; host_data=8'h55; host_wr=1;
		@(negedge clk); host_wr=0; download=0;
		repeat(5) @(negedge clk);
		if(loaded || host_wait || writes!=84) $fatal(1,"Early download completion");
		force_stall=0;
		wait(loaded); fifo_full=0;
		wait(fifo_count==22);
		repeat(5) @(negedge clk);
		if(writes!=85 || starts!=1 || version!=2 || !loaded)
			$fatal(1,"Short image/final write/no autoplay");
		eject=1; @(negedge clk); eject=0;
		repeat(2) @(negedge clk);
		if(loaded || host_wait || rd || we) $fatal(1,"Eject failed");
		$display("PASS: TAP transport, DDR byte lanes, stalled commands, busy readvalid, bounds, EOF, reload");
		$finish;
	end
	initial begin #100000; $fatal(1,"Timeout"); end
endmodule
