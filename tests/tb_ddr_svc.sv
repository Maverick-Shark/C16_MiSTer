`timescale 1ns/1ps
// Exercises the actual DDR service used by sys_top with ALSA disabled.
module tb_ddr_svc;
 reg clk=0; always #5 clk=~clk;
 reg waitrequest=1, valid=0, req=0;
 reg [63:0] data=0;
 wire [7:0] burst, be, bcnt;
 wire [28:0] addr;
 wire [63:0] wd, q;
 wire rd, we, ready;
 ddr_svc dut(.clk(clk),.ram_waitrequest(waitrequest),.ram_burstcnt(burst),
 .ram_addr(addr),.ram_readdata(data),.ram_read_ready(valid),.ram_read(rd),
 .ram_writedata(wd),.ram_byteenable(be),.ram_write(we),.ram_bcnt(bcnt),
 .ch0_addr(29'd0),.ch0_burst(8'd1),.ch0_req(1'b0),.ch0_data(),.ch0_ready(),
 .ch1_addr(29'h03a00000),.ch1_burst(8'd2),.ch1_data(q),.ch1_req(req),.ch1_ready(ready));
 initial begin
  repeat(10) @(negedge clk);
  if(rd!==0 || we!==0) $fatal(1,"Idle DDR traffic");
  req=1;
  @(negedge clk);
  repeat(4) begin
   if(rd!==1 || addr!==29'h03a00000 || burst!==8'd2) $fatal(1,"Lost stalled command");
   @(negedge clk);
  end
  waitrequest=0;
  @(negedge clk);
  if(rd!==0) $fatal(1,"Command not accepted");
  waitrequest=1; data=64'h1234; valid=1;
  @(negedge clk);
  if(ready!==1 || q!==64'h1234 || bcnt!==0) $fatal(1,"Lost first read beat");
  data=64'h5678;
  @(negedge clk);
  if(ready!==1 || q!==64'h5678 || bcnt!==1) $fatal(1,"Lost final read beat");
  valid=0;
  repeat(5) @(negedge clk);
  if(rd!==0 || ready!==0 || we!==0) $fatal(1,"Did not return idle");
  $display("PASS: disabled channel, idle startup, command stalls, independent readvalid");
  $finish;
 end
 initial begin #10000; $fatal(1,"Timeout"); end
endmodule
