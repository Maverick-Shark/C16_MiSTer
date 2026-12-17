`timescale 1ns/1ps
`define S board.sys_top
`define M board.sys_top.sysmem
`define E board.sys_top.emu
module tb_recover;
    ch96_top board();
    reg refclk=0, sysclk=0, clk100=0, hps_reset_n=0, vs=0, stall=0;
    always #10 refclk=~refclk;
    always #5 clk100=~clk100;
    always #17.621 sysclk=~sysclk;
    reg [31:0] gp=32'h40000000;
    integer i, words=0;
    localparam integer STRLEN=$bits(`E.CONF_STR)/8;
    reg [7:0] expected;
    initial begin
        force board.clk_50m=refclk;
        force `M.clock=clk100;
        force `M.init_reset_n=1'b1;
        force `M.hps_h2f_reset_n=hps_reset_n;
        force `E.clk_sys=sysclk;
        force `S.gp_out=gp;
        force `S.HDMI_TX_VS=vs;
        force `M.f2h_ram1_waitrequest=1'b1;
        force `M.f2h_ram1_readdatavalid=1'b0;
    end
`ifdef C16_CH96_DIAG
    reg pixel=0;
    always #6.734 pixel=~pixel;
    initial force `S.hdmi_tx_clk=pixel;
`endif
    task cycles(input integer n);repeat(n) @(negedge sysclk);endtask
    task enable(input [2:0] select);
        begin gp[20:18]=select; cycles(5); end
    endtask
    task word(input [15:0] data);
        begin
            gp[15:0]=data; cycles(1); gp[17]=1;
            wait(`S.gp_in[17]===1'b1);
            cycles(1); gp[17]=0;
            wait(`S.gp_in[17]===1'b0);
            words=words+1;
            cycles(1);
        end
    endtask
    task handshake;
        begin
            gp=32'h40000000; cycles(10);
            if(`S.reset_req!==1) $fatal(1,"host reset failed");
            gp=0; cycles(10); gp=32'h80000000; cycles(10);
            if(`S.reset!==0 || `S.reset_req!==0) $fatal(1,"release failed");
        end
    endtask
    initial begin
        cycles(10); hps_reset_n=1; handshake();
        // A floating EXT_BUS makes the response unknown in four-state RTL.
        // Quartus can still optimize the unused mux input away.
`ifdef LEGACY
        enable(4); word('h14); word(0);
        if(`E.hps_io.io_dout[7:0]!==8'h43 || `E.hps_io.EXT_BUS[32]!==1'bz ||
           ^`S.gp_in[7:0]!==1'bx) $fatal(1,"expected legacy undriven EXT_BUS");
        $display("REPRODUCED menu read internal=%h host=%h ext_select=%b",`E.hps_io.io_dout[7:0],`S.gp_in[7:0],`E.hps_io.EXT_BUS[32]);
        enable(0); words=0;
`endif
        // This is a platform reset pulse with GPO held in normal run mode.
        hps_reset_n=0; cycles(10);
        if(`S.reset!==1) $fatal(1,"did not see HPS reset");
        hps_reset_n=1; cycles(100);
`ifdef LEGACY
        if(`S.reset_req!==1 || `S.reset!==1) $fatal(1,"legacy self-latch not observed");
        $display("REPRODUCED platform reset still holding HDMI PLL in reset after source released");
        handshake();
`else
        if(`S.reset_req!==0 || `S.reset!==0) $fatal(1,"platform reset self-latched");
        $display("PASS platform reset pulse releases independently of host reset");
`endif
`ifndef LEGACY
        gp=32'h40000000; cycles(5);
        if(`S.reset_req!==1) $fatal(1,"host assertion lost");
        gp=32'h80000000; cycles(8);
        if(`S.reset_req!==0) $fatal(1,"direct stable host release lost");
        gp=0; cycles(5);
        if(`S.reset_req!==0 || `S.core_magic!==32'h5ca623a4) $fatal(1,"bad ID read");
        gp=32'h80000000; cycles(5);
        $display("PASS explicit host assertion, direct release and 0x5ca623a4 core ID");
`endif
        if(`S.scaler_out!==0) $fatal(1,"output enabled before configuration");
        enable(4);
        fork
          begin word(16'h30); end
          begin
            cycles(80);
`ifdef LEGACY
            if(`S.vs_wait!==1 || `S.io_ack!==0) $fatal(1,"legacy VS wait not observed");
            $display("REPRODUCED wait for nonexistent VS blocks host before video config, GPO=%08x",gp);
            $finish;
`else
            if(words!=1 || `S.vs_wait!==0) $fatal(1,"startup UIO_WAIT_VSYNC blocked setup");
`endif
          end
        join
        enable(0); enable(4); word('h31); word(0);
        enable(0); enable(4); word('h1e); repeat(8) word(0);
        enable(0); enable(4); word('h14);
        for (i=0;i<=STRLEN;i=i+1) begin
            word(0);
            expected=(i==STRLEN) ? 0 : `E.CONF_STR[(STRLEN-1-i)*8+:8];
            if(`S.gp_in[7:0]!==expected)
                $fatal(1,"bad host string index=%0d expected=%h got=%h io_dout=%h ext=%b",i,expected,`S.gp_in[7:0],`E.hps_io.io_dout,`E.hps_io.EXT_BUS[32]);
        end
        $display("PASS host read the entire %0d-byte configuration string and terminator",STRLEN);
        enable(0); enable(4); word('h20); word(1280); word(110); word(40); word(220); word(720); word(5); word(5); word(20);
        enable(0); enable(4); word(1); word(0);
        if(!`S.scaler_out || !`S.cfg_set || `S.WIDTH!==1280 || `S.HEIGHT!==720) $fatal(1,"no scaler enable");
        $display("PASS HPS configured output after pre-video wait");
`ifdef C16_CH96_DIAG
        if(`S.gp_in[27:21]!==7'b0000001) $fatal(1,"GPI bit mapping at idle");
        if({board.loan_io_out[22],board.loan_io_out[25],board.loan_io_out[32]}!==3'b111)
            $fatal(1,"D6/D7/D8 host status");
        // Seed the last count before rollover to check LED routing.
        @(negedge sysclk); `S.diag_core=25'h0ffffff;
        cycles(1);
        if(board.loan_io_out[14]!==1) $fatal(1,"D5 heartbeat");
        @(negedge pixel); `S.diag_pixel=26'h1ffffff;
        @(negedge pixel); if(board.LED_BLUE!==1) $fatal(1,"D10 heartbeat");
        `S.diag_frames=31;
`else
        if(`S.gp_in[27:21]!==0) $fatal(1,"nonzero reserved GPI bits");
`endif
        enable(0); enable(4);
        fork
          begin word('h30); end
          begin
            cycles(40);
            if(`S.vs_wait!==1 || `S.io_ack!==0) $fatal(1,"real frame wait skipped");
`ifdef C16_CH96_DIAG
            if(`S.gp_in[27:21]!==7'b0110011) $fatal(1,"GPI status during VS wait");
`endif
            vs=1; cycles(8); vs=0;
          end
        join
        $display("PASS normal synchronization waits for a real VS rising edge");
`ifdef C16_CH96_DIAG
        if(board.LED_YELLOW!==1) $fatal(1,"D9 heartbeat");
        $display("PASS physical LED routing D5-D10 and GPI[27:21] status");
`endif
`ifndef LEGACY
        enable(0); enable(4);
        fork
          begin word('h30); end
          begin
            cycles(40);
            if(`S.vs_timeout<10 || `S.io_ack!==0) $fatal(1,"missing counter");
            // Accelerate only the middle of the 2^21-cycle interval.
            `S.vs_timeout=21'h1ffff0;
            cycles(15);
            if(`S.vs_wait!==1 || `S.io_ack!==0) $fatal(1,"early timeout");
            cycles(1);
            if(`S.vs_wait!==0) $fatal(1,"missing timeout");
          end
        join
        $display("PASS missing VS sync wait expires at the counter boundary");
        enable(0); enable(4); word(1); word(0);
        enable(0); enable(4);
        gp[15:0]='h30; cycles(1); gp[17]=1; cycles(15);
        if(`S.vs_wait!==1 || `S.io_ack!==0) $fatal(1,"no wait to abort");
        gp[17]=0; enable(0); cycles(5);
        if(`S.vs_wait!==0 || `S.io_ack!==0) $fatal(1,"aborted wait held host");
        $display("PASS aborted VS transaction does not hold the next command");
`endif
        enable(0); enable(4);
        fork
          begin word('h30); end
          begin
            cycles(40);
            if(`S.vs_wait!==1 || `S.io_ack!==0) $fatal(1,"second frame wait skipped");
            gp[31:30]=1; cycles(30);
            if(`S.vs_wait!==0) $fatal(1,"stale sync wait during reset");
          end
        join
        handshake();
        $display("PASS host reset cancels wait and releases the next transaction");
        $finish;
    end
    initial begin #1200000; $fatal(1,"timeout GPO=%08x ACK=%b VS wait=%b",gp,`S.io_ack,`S.vs_wait);end
endmodule
