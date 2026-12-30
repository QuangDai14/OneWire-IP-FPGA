`timescale 1ns / 1ps

module tb_onewire_core;

    reg        clk = 0;
    reg        rst_n = 0;
    reg        start = 0;
    reg  [1:0] cmd = 0;
    reg        tx_bit = 0;

    wire       busy;
    wire       done;
    wire       presence;
    wire       rx_bit;
    wire       line_lvl;

    wire       dq_i;
    wire       dq_o;
    wire       dq_t;

    // Bus 1-Wire v?i ?i?n tr? pull-up gi? l?p (tri1 t? kéo lên 1 khi th? n?i)
    tri1 dq;
    reg  slave_drive_low = 0;

    assign dq   = (dq_t == 1'b0) ? dq_o : 1'bz;
    assign dq   = slave_drive_low ? 1'b0 : 1'bz;
    assign dq_i = dq;

    // T?o clock 100 MHz (chu k? 10 ns)
    always #5 clk = ~clk;

    onewire_core #(.CLK_FREQ_MHZ(100)) dut (
        .clk      (clk),
        .rst_n    (rst_n),
        .start    (start),
        .cmd      (cmd),
        .tx_bit   (tx_bit),
        .busy     (busy),
        .done     (done),
        .presence (presence),
        .rx_bit   (rx_bit),
        .line_lvl (line_lvl),
        .dq_i     (dq_i),
        .dq_o     (dq_o),
        .dq_t     (dq_t)
    );

    // Bi?n ?i?u khi?n Slave gi? l?p
    reg [1:0] slave_mode = 0; // 0: OFF, 1: PRESENCE, 2: RX_BYTE, 3: TX_BYTE
    reg [7:0] slave_rx_byte = 8'h00;
    reg [7:0] slave_tx_byte = 8'h3C;
    integer   s_bit_idx = 0;
    time      t_fall, t_low;

    // Mô hình Slave 1-Wire ??n gi?n
    always begin
        @(negedge dq);
        t_fall = $time;
        case (slave_mode)
            2'd1: begin // Ch? ?? tr? l?i Presence
                @(posedge dq);
                t_low = $time - t_fall;
                if (t_low >= 480000) begin
                    #30000;               // Ch? 30 us
                    slave_drive_low = 1;  // Kéo th?p t?o Presence
                    #120000;              // Gi? 120 us
                    slave_drive_low = 0;  // Th? bus
                end
            end
            2'd2: begin // Ch? ?? nh?n d? li?u t? Master
                #30000; // L?y m?u sau s??n xu?ng 30 us
                slave_rx_byte[s_bit_idx] = dq;
                s_bit_idx = s_bit_idx + 1;
                if (dq === 1'b0) @(posedge dq);
            end
            2'd3: begin // Ch? ?? g?i d? li?u v? Master
                if (slave_tx_byte[s_bit_idx] == 1'b0) begin
                    #1000;
                    slave_drive_low = 1;
                    #30000;
                    slave_drive_low = 0;
                end else begin
                    #30000;
                end
                s_bit_idx = s_bit_idx + 1;
            end
            default: #1000;
        endcase
    end

    // Task g?i l?nh Master
    task run_cmd(input [1:0] c, input b);
        begin
            @(posedge clk);
            cmd    <= c;
            tx_bit <= b;
            start  <= 1'b1;
            @(posedge clk);
            start  <= 1'b0;
            @(posedge done);
            @(posedge clk);
        end
    endtask

    integer i;
    reg [7:0] master_rx_byte;

    initial begin
        rst_n = 0;
        #100;
        rst_n = 1;
        #1000;

        // TEST 1: Reset khi không có Slave
        slave_mode = 2'd0;
        run_cmd(2'd0, 1'b0);
        if (presence == 1'b0) $display("[PASS] Test 1: No slave -> presence = 0");
        else                  $display("[FAIL] Test 1: Expected presence = 0");

        // TEST 2: Reset khi có Slave
        slave_mode = 2'd1;
        run_cmd(2'd0, 1'b0);
        if (presence == 1'b1) $display("[PASS] Test 2: Slave present -> presence = 1");
        else                  $display("[FAIL] Test 2: Expected presence = 1");

        // TEST 3: Ghi 1 byte (0xA5, LSB tr??c)
        slave_mode = 2'd2;
        s_bit_idx  = 0;
        slave_rx_byte = 8'h00;
        for (i = 0; i < 8; i = i + 1) begin
            run_cmd(2'd1, (8'hA5 >> i) & 1'b1);
        end
        if (slave_rx_byte == 8'hA5) $display("[PASS] Test 3: Write byte 0x%02X OK", slave_rx_byte);
        else                        $display("[FAIL] Test 3: Slave got 0x%02X, expected 0xA5", slave_rx_byte);

        // TEST 4: ??c 1 byte (0x3C, LSB tr??c)
        slave_mode    = 2'd3;
        s_bit_idx     = 0;
        slave_tx_byte = 8'h3C;
        master_rx_byte = 8'h00;
        for (i = 0; i < 8; i = i + 1) begin
            run_cmd(2'd2, 1'b0);
            master_rx_byte[i] = rx_bit;
        end
        if (master_rx_byte == 8'h3C) $display("[PASS] Test 4: Read byte 0x%02X OK", master_rx_byte);
        else                         $display("[FAIL] Test 4: Master got 0x%02X, expected 0x3C", master_rx_byte);

        #50000;
        $display("=== SIMULATION FINISHED ===");
        $finish;
    end

endmodule