// Exercise the real emu and hps_io file command path. Drive only the unrelated
// system inputs, cassette FIFO status, and a single-beat Avalon memory model.
`timescale 1ns/1ps
module tb_tap_io;
    reg clk=0, reset=1;
    always #5 clk=~clk;
    reg fp=0, strobe=0;
    reg [15:0] host_word=0;
    tri [45:0] bus;
    assign bus[35:33]={fp,1'b0,strobe};
    assign bus[31:16]=host_word;
    tri [3:0] adc_bus;
    assign adc_bus[2]=1'b0; // silent ADC on DE10-Nano
    reg stall=0, valid=0, variable_latency=0;
    reg [7:0] lfsr=8'h61;
    always @(posedge clk) lfsr <= {lfsr[6:0],lfsr[7]^lfsr[5]^lfsr[4]^lfsr[3]};
    wire busy=stall || valid || (variable_latency && lfsr[0]);
    reg [63:0] read_data;
    wire [28:0] address;
    wire [7:0] be;
    wire [63:0] write_data;
    wire rd, we;
    reg [127:0] status=0;
    reg fifo_full=1, finish=0;
    emu dut(.RESET(reset),.HPS_BUS(bus),.ADC_BUS(adc_bus),.DDRAM_BUSY(busy),
        .DDRAM_DOUT_READY(valid),.DDRAM_DOUT(read_data),.DDRAM_ADDR(address),
        .DDRAM_WE(we),.DDRAM_RD(rd),.DDRAM_BE(be),.DDRAM_DIN(write_data));
    initial begin
        force dut.clk_sys=clk;
        force dut.status=status;
        force dut.buttons=0;
        force dut.cass_run=1; // motor stopped while the FIFO prefills
        force dut.tap_wrfull=fifo_full;
        force dut.tap_finish=finish;
    end
`ifdef MISTER_CHAMELEON96
    localparam BASE=29'h03400000;
`else
    localparam BASE=29'h06000000;
`endif
    reg [63:0] memory[0:15], last_word;
    reg [7:0] image[0:127];
    integer writes=0, pushes=0, plays=0;
    integer read_delay=0, length=0;
    reg [28:0] read_word;
    localparam LAST=BASE+29'h3fffff;
    always @(posedge clk) begin
        valid <= 0;
        if(!busy && (rd || we)) begin
            if(address < BASE || (address >= BASE+16 && address != LAST)) $fatal(1,"out-of-window command %h",address);
            if(we) begin
                writes <= writes+1;
                for(integer i=0;i<8;i=i+1)
                    if(be[i]) begin
                        if(address==LAST) last_word[i*8+:8] <= write_data[i*8+:8];
                        else memory[address-BASE][i*8+:8] <= write_data[i*8+:8];
                    end
            end
            if(rd) begin
                if(read_delay!=0) $fatal(1,"overlapping reads");
                read_delay <= variable_latency ? 1+lfsr[4:1] : 4;
                if((address-BASE)*8 >= length) $fatal(1,"read past image");
                read_word <= address;
            end
        end
        if(read_delay>0) begin
            read_delay <= read_delay-1;
            if(read_delay==1) begin
                read_data <= read_word==LAST ? last_word : memory[read_word-BASE];
                valid <= 1;
            end
        end
        if(dut.c1530.host_tap_wrreq && !dut.c1530.restart_tape) begin
            if(dut.tap_wrfull || pushes>length) $fatal(1,"FIFO overrun");
            if(pushes<128 && pushes<length && dut.c1530.host_tap_in !== image[pushes])
                $fatal(1,"FIFO[%0d] expected %h got %h",pushes,image[pushes],dut.c1530.host_tap_in);
            if(pushes=='h1ffffff && dut.c1530.host_tap_in !== 8'he7) $fatal(1,"last byte lost");
            if(pushes==length && dut.c1530.host_tap_in !== 0) $fatal(1,"invalid guard byte");
            pushes <= pushes+1;
        end
        if(dut.tap_autoplay && !dut.c1530.restart_tape) plays <= plays+1;
    end

    // hps_io pipelines the write strobe. The host observes ioctl_wait
    // between words and can de-select the file transport between commands.
    task word(input [15:0] value);
        begin
            wait(bus[37]===1'b0);
            @(negedge clk); fp=1; host_word=value; strobe=1;
            @(negedge clk); strobe=0;
            repeat(3) @(negedge clk);
        end
    endtask
    task deselect;
        begin @(negedge clk); fp=0; repeat(2) @(negedge clk); end
    endtask
    task start_file(input [26:0] offset);
        begin
            word('h55); word('h41); deselect();
            word('h53); word(1); word(offset[15:0]); word({5'b0,offset[26:16]}); deselect();
            word('h54);
        end
    endtask
    task end_file;
        begin deselect(); word('h53); word(0); deselect(); end
    endtask
    task upload(input integer size);
        begin
            length=size;
            start_file(0);
            for(integer i=0;i<size;i=i+1) word(image[i]);
            end_file();
        end
    endtask
    localparam [95:0] SIGNATURE="C16-TAPE-RAW";
    time edge_time;
    integer prior_writes;
    initial begin
        for(integer i=0;i<128;i=i+1) image[i]=8'hc1+i;
        image[12]=2;
        repeat(5) @(negedge clk); reset=0;
        upload(24);
        repeat(8) @(negedge clk);
        if(writes!=24 || !dut.tap_loaded || plays!=1 || dut.tap_version!==2)
            $fatal(1,"short TAP lost before PLAY: writes=%0d mounted=%b autoplay=%0d",writes,dut.tap_loaded,plays);
        fifo_full=0;
        wait(pushes==4);
        @(negedge clk); fifo_full=1;
        repeat(20) @(negedge clk);
        if(pushes!=4) $fatal(1,"wrote through FIFO full");
        fifo_full=0;
        wait(pushes==length+1);
        repeat(20) @(negedge clk);
        if(!dut.tap_loaded) $fatal(1,"prefetching the final byte ejected the tape");
        finish=1; repeat(2) @(negedge clk); finish=0;
        if(dut.tap_loaded) $fatal(1,"EOF did not eject the tape");

        // A nonzero initial offset would expose old DDR contents before it.
        prior_writes=writes;
        start_file(27'h2000000); word(8'hcc); end_file();
        if(writes!=prior_writes || dut.tap_loaded) $fatal(1,"oversized address aliased");

        // Reset and unload release ioctl_wait, even for an active upload.
        fifo_full=1; pushes=0; status[10]=1;
        upload(20);
        if(dut.tap_loaded) $fatal(1,"header-only image mounted");
        upload(96);
        repeat(4) @(negedge clk);
        if(!dut.tap_loaded || plays!=1) $fatal(1,"manual playback mode failed");
        // Start another upload with an old read held on the bus.
        stall=1; fifo_full=0;
        wait(rd); @(negedge clk); fifo_full=1;
        start_file(0);
        word(8'h5a);
        if(bus[37]!==1) $fatal(1,"missing backpressure for replacement tape");
        stall=0;
        for(integer i=1;i<23;i=i+1) word(image[i]);
        end_file();
        image[0]=8'h5a; length=23; fifo_full=0;
        wait(pushes==24);
        status[18]=1; repeat(2) @(negedge clk); status[18]=0;
        if(dut.tap_loaded || bus[37]!==0) $fatal(1,"unload failed");
        // Fast-forward the sequential upload count, keeping the real HPS
        // counter, bridge, last DDR word, and EOF handling in the test.
        fifo_full=1;
        start_file(27'h1ffffff); dut.tap_size=26'h1ffffff;
        word(8'he7); end_file(); repeat(3) @(negedge clk);
        if(!dut.tap_loaded || dut.tap_size!==26'h2000000) $fatal(1,"full TAP size wrapped");
        dut.tap_play_addr=26'h1ffffff; pushes='h1ffffff; length='h2000000;
        fifo_full=0; wait(pushes==length+1); @(negedge clk); fifo_full=1;
        if(!dut.tap_loaded) $fatal(1,"full TAP lost at EOF");

        start_file(27'h1ffffff); dut.tap_size=26'h1ffffff;
        prior_writes=writes; word(8'he7);
        word(8'haa); word(8'hbb); end_file();
        if(writes!=prior_writes+1 || dut.tap_loaded) $fatal(1,"oversized TAP mounted");

        image[12]=3; upload(24); image[12]=1;
        if(dut.tap_loaded) $fatal(1,"unsupported TAP version mounted");

        // A reset during a stalled write must drain the bus transaction
        // and reject the rest of that transfer. A fresh upload must work.
        start_file(0); stall=1; word(8'h55); wait(we);
        reset=1; repeat(3) @(negedge clk); reset=0; stall=0;
        for(integer i=1;i<24;i=i+1) word(image[i]);
        end_file();
        if(dut.tap_loaded || bus[37]!==0) $fatal(1,"partial upload mounted after reset");
        upload(24);
        if(!dut.tap_loaded) $fatal(1,"no recovery after reset");
        // Run through the actual FIFO and decoder to the 8501 port pin.
        // This valid v2 image has 80 half waves, including a leading escape.
        status[18]=1; repeat(2) @(negedge clk); status=0;
        release dut.tap_wrfull; release dut.tap_finish; release dut.cass_run;
        force dut.key_play=0; force dut.cass_motor=0;
        for(integer i=0;i<12;i=i+1) image[i]=SIGNATURE[(11-i)*8+:8];
        image[12]=2; image[13]=2; image[14]=0; image[15]=0;
        image[16]=83; image[17]=0; image[18]=0; image[19]=0;
        image[20]=0; image[21]=20; image[22]=0; image[23]=0;
        for(integer i=24;i<103;i=i+1) image[i]=1;
        pushes=0;
        fifo_full=0; // external FIFO-full stimulus has been released
        variable_latency=1;
        upload(103);
        wait(dut.cass_sense===0);
        @(negedge dut.c16.port_in[4]);
        for(integer i=0;i<80;i=i+1) begin
            edge_time=$time;
            @(dut.c16.port_in[4]);
            if($isunknown(dut.c16.port_in[4]) ||
               $time-edge_time != 10*32*((i==0) ? 20 : 8))
                $fatal(1,"8501 cassette edge %0d took %0t",i,$time-edge_time);
        end
        wait(!dut.tap_loaded);
        if(pushes!=104) $fatal(1,"incomplete cassette stream");
        $display("PASS: HPS upload, bounds, FIFO, reload and 80 TAP half waves at the 8501 port");
        $finish;
    end
    initial begin #1000000; $fatal(1,"timeout in file I/O or cassette playback"); end
endmodule
