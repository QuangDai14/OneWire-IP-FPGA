`timescale 1ns / 1ps
// Simulation only. Add to Simulation Sources, select tb_onewire_ip as sim top.
// AXI addresses here are byte offsets inside the IP, not SoC addresses.
module tb_onewire_ip;
  localparam [3:0] CTRL=4'h0, STATUS=4'h4, TX_DATA=4'h8, RX_DATA=4'hC;
  localparam [31:0] RESET_CMD=32'h8, WRITE_CMD=32'h9, READ_CMD=32'hA;
  reg clk=0, rst_n=0;
  always #5 clk = ~clk;
  reg [3:0] test_id=0;
  reg [3:0] awaddr=0, araddr=0;
  reg [31:0] wdata=0, data_read=0;
  reg awvalid=0, wvalid=0, arvalid=0;
  wire awready, wready, bvalid, arready, rvalid;
  wire [1:0] bresp, rresp;
  wire [31:0] rdata;
  wire bready=1'b1, rready=1'b1;
  reg slave_drive_low=0;
  tri1 dq;
  assign dq = slave_drive_low ? 1'b0 : 1'bz;

  onewire_ip_v1_0 dut (
    .dq_pin(dq), .s00_axi_aclk(clk), .s00_axi_aresetn(rst_n),
    .s00_axi_awaddr(awaddr), .s00_axi_awprot(3'b000),
    .s00_axi_awvalid(awvalid), .s00_axi_awready(awready),
    .s00_axi_wdata(wdata), .s00_axi_wstrb(4'hF),
    .s00_axi_wvalid(wvalid), .s00_axi_wready(wready),
    .s00_axi_bresp(bresp), .s00_axi_bvalid(bvalid), .s00_axi_bready(bready),
    .s00_axi_araddr(araddr), .s00_axi_arprot(3'b000),
    .s00_axi_arvalid(arvalid), .s00_axi_arready(arready),
    .s00_axi_rdata(rdata), .s00_axi_rresp(rresp),
    .s00_axi_rvalid(rvalid), .s00_axi_rready(rready)
  );

  // Observation only. All commands and result checks use AXI.
  wire dq_t = dut.dq_t_w;
  wire ow_start = dut.onewire_ip_v1_0_S00_AXI_inst.ow_start;
  wire busy = dut.onewire_ip_v1_0_S00_AXI_inst.ow_busy;
  wire done = dut.onewire_ip_v1_0_S00_AXI_inst.ow_done;
  wire presence = dut.onewire_ip_v1_0_S00_AXI_inst.ow_presence;
  wire rx_bit = dut.onewire_ip_v1_0_S00_AXI_inst.ow_rx_bit;
  wire [3:0] state = dut.onewire_ip_v1_0_S00_AXI_inst.u_onewire_core.state;
  reg [3:0] status_seen=0;
  integer errors=0, before_test=0;
  time t0, low_ns, slot_ns;

  task check_value;
    input [31:0] actual, expected;
    input [8*36-1:0] label_text;
    begin
      if (actual !== expected) begin
        errors=errors+1;
        $display("[FAIL] Test %0d %0s got=%h expected=%h at %0d ns",
          test_id,label_text,actual,expected,$time);
      end
    end
  endtask

  // Launch on falling edges, sample handshakes on rising edges.
  task axi_write;
    input [3:0] addr;
    input [31:0] value;
    begin
      @(negedge clk);
      awaddr=addr; wdata=value; awvalid=1; wvalid=1;
      fork
        begin
          @(posedge clk); while (awready !== 1'b1) @(posedge clk);
          @(negedge clk); awvalid=0;
        end
        begin
          @(posedge clk); while (wready !== 1'b1) @(posedge clk);
          @(negedge clk); wvalid=0;
        end
      join
      @(posedge clk); while (bvalid !== 1'b1) @(posedge clk);
      check_value(bresp,0,"BRESP");
    end
  endtask

  task axi_read;
    input [3:0] addr;
    begin
      @(negedge clk); araddr=addr; arvalid=1;
      @(posedge clk); while (arready !== 1'b1) @(posedge clk);
      @(negedge clk); arvalid=0;
      @(posedge clk); while (rvalid !== 1'b1) @(posedge clk);
      data_read=rdata;
      if (addr==STATUS) status_seen=rdata[3:0];
      check_value(rresp,0,"RRESP");
    end
  endtask

  task next_test;
    input [3:0] id;
    begin
      #1000; test_id=id; before_test=errors;
    end
  endtask
  task report_test;
    input [8*48-1:0] label_text;
    begin
      if (before_test==errors) $display("[PASS] Test %0d - %0s",test_id,label_text);
    end
  endtask

  // Monitor the Master separately from the shared wire when Slave sends 0.
  task measure;
    input [31:0] expected_low, expected_slot;
    begin
      @(negedge dq_t); t0=$time;
      @(posedge dq_t); low_ns=$time-t0;
      check_value(low_ns,expected_low,"Master low (ns)");
      @(negedge busy); slot_ns=$time-t0;
      check_value(slot_ns,expected_slot,"Slot (ns)");
      $display("  Test %0d: Master low=%0d ns, slot=%0d ns",test_id,low_ns,slot_ns);
    end
  endtask

  task command;
    input [31:0] opcode, expected_low, expected_slot;
    begin
      fork
        measure(expected_low,expected_slot);
        begin
          axi_write(CTRL,opcode);
          axi_read(STATUS);
          check_value(status_seen[1:0],2'b01,"BUSY=1 DONE=0");
        end
        begin
          @(negedge dq);
          case (test_id)
            4: begin // Presence after release
              @(posedge dq); #30000; slave_drive_low=1;
              #120000; slave_drive_low=0;
            end
            6,7: begin // Slave samples a written bit
              #30000; check_value(dq,(test_id==6),"Slave sample at 30 us");
            end
            9: begin // Slave transmits 0
              #1000; slave_drive_low=1; #30000; slave_drive_low=0;
            end
            default: slave_drive_low=0;
          endcase
        end
      join
      repeat (3) @(posedge clk);
      axi_read(STATUS);
      check_value(status_seen[1:0],2'b10,"BUSY=0 DONE=1");
      check_value(status_seen[3],1,"Idle DQ");
    end
  endtask

  initial begin
    #5000000;
    $display("[FAIL] TIMEOUT at test %0d",test_id);
    $finish;
  end
  initial begin
    test_id=1;
    #250; rst_n=1; repeat (5) @(posedge clk);
    axi_read(STATUS); check_value(data_read,32'h8,"Initial STATUS");
    axi_read(CTRL); check_value(data_read,0,"Initial CTRL");
    axi_read(TX_DATA); check_value(data_read,0,"Initial TX");
    report_test("AXI reset and idle");

    next_test(2);
    axi_write(TX_DATA,1); axi_read(TX_DATA); check_value(data_read,1,"TX=1");
    axi_write(TX_DATA,0); axi_read(TX_DATA); check_value(data_read,0,"TX=0");
    report_test("TX_DATA write and readback");

    next_test(3);
    command(RESET_CMD,480000,960000);
    check_value(status_seen[2],0,"No presence");
    report_test("Reset without Slave");

    next_test(4);
    command(RESET_CMD,480000,960000);
    check_value(status_seen[2],1,"Presence");
    report_test("Reset with Slave");

    next_test(5);
    axi_write(TX_DATA,0); command(WRITE_CMD,60000,70000);
    report_test("BUSY and DONE during a write-0 slot");

    next_test(6);
    axi_write(TX_DATA,1); command(WRITE_CMD,6000,70000);
    report_test("Write bit 1");

    next_test(7);
    axi_write(TX_DATA,0); command(WRITE_CMD,60000,70000);
    report_test("Write bit 0");

    next_test(8);
    command(READ_CMD,4000,70000);
    axi_read(RX_DATA); check_value(data_read,1,"RX=1");
    report_test("Read bit 1");

    next_test(9);
    command(READ_CMD,4000,70000);
    axi_read(RX_DATA); check_value(data_read,0,"RX=0");
    report_test("Read bit 0");
    #1000;
    if (errors==0) $display("ALL 9 TESTS PASSED");
    else $display("FAILED: %0d check(s)",errors);
    $finish;
  end
endmodule
