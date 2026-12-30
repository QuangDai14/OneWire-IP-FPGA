`timescale 1ns / 1ps

module onewire_core #(
    parameter integer CLK_FREQ_MHZ = 100 // Clock h? th?ng 100 MHz
)(
    input  wire       clk,
    input  wire       rst_n,      // Reset tích c?c m?c th?p
    input  wire       start,      // Xung 1 chu k? ?? b?t ??u l?nh
    input  wire [1:0] cmd,        // 0: RESET, 1: WRITE_BIT, 2: READ_BIT
    input  wire       tx_bit,     // Bit c?n ghi (khi cmd == 1)

    output wire       busy,       // 1 = ?ang th?c thi l?nh
    output reg        done,       // Xung 1 chu k? khi hoàn thành
    output reg        presence,   // 1 = phát hi?n Slave sau l?nh RESET
    output reg        rx_bit,     // Bit ??c ???c sau l?nh READ_BIT
    output wire       line_lvl,   // Tr?ng thái t?c th?i c?a dây DQ (?? debug)

    // Giao ti?p 3 tr?ng thái t?i IOBUF
    input  wire       dq_i,       // ??c t? chân DQ
    output wire       dq_o,       // Luôn là 0 (Open-Drain)
    output reg        dq_t        // 0 = kéo dây xu?ng GND, 1 = th? n?i (Hi-Z)
);

    // Mã l?nh
    localparam [1:0] CMD_RESET     = 2'd0;
    localparam [1:0] CMD_WRITE_BIT = 2'd1;
    localparam [1:0] CMD_READ_BIT  = 2'd2;

    // Timing chu?n 1-Wire (??n v?: micro-giây - us)
    localparam [9:0] T_RST_LOW  = 10'd480; // Kéo th?p 480 us
    localparam [9:0] T_RST_WAIT = 10'd70;  // Ch? 70 us r?i l?y m?u Presence
    localparam [9:0] T_RST_REC  = 10'd410; // Ch? n?t 410 us (t?ng 960 us)

    localparam [9:0] T_WR1_LOW  = 10'd6;   // Write 1: th?p 6 us
    localparam [9:0] T_WR1_REC  = 10'd64;  // Write 1: th? 64 us (t?ng 70 us)
    localparam [9:0] T_WR0_LOW  = 10'd60;  // Write 0: th?p 60 us
    localparam [9:0] T_WR0_REC  = 10'd10;  // Write 0: th? 10 us (t?ng 70 us)

    // Read Bit: th?p 4 us + ch? 9 us = l?y m?u t?i m?c 13 us (an toàn tr??c h?n 15 us)
    localparam [9:0] T_RD_LOW   = 10'd4;
    localparam [9:0] T_RD_WAIT  = 10'd9;
    localparam [9:0] T_RD_REC   = 10'd57;  // T?ng 4 + 9 + 57 = 70 us

    // Tr?ng thái FSM
    localparam [3:0] S_IDLE     = 4'd0,
                     S_RST_LOW  = 4'd1,
                     S_RST_WAIT = 4'd2,
                     S_RST_REC  = 4'd3,
                     S_WR_LOW   = 4'd4,
                     S_WR_REC   = 4'd5,
                     S_RD_LOW   = 4'd6,
                     S_RD_WAIT  = 4'd7,
                     S_RD_REC   = 4'd8;

    reg [3:0]  state;
    reg [7:0]  clk_cnt;   // ??m 0..99 ?? t?o 1 us
    reg [9:0]  us_cnt;    // B? ??m micro-giây cho t?ng pha
    reg        tx_bit_r;  // Ch?t bit c?n ghi

    // ??ng b? 2 t?ng Flip-Flop cho ngõ vào dq_i (ch?ng metastability)
    reg dq_sync1, dq_sync2;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            dq_sync1 <= 1'b1;
            dq_sync2 <= 1'b1;
        end else begin
            dq_sync1 <= dq_i;
            dq_sync2 <= dq_sync1;
        end
    end

    wire dq_sync   = dq_sync2;
    wire tick_1us  = (clk_cnt == (CLK_FREQ_MHZ - 1));

    assign dq_o     = 1'b0; // Chu?n Open-Drain: không bao gi? lái m?c 1
    assign busy     = (state != S_IDLE);
    assign line_lvl = dq_sync;

    // B? ??m chia xung 1 us (reset v? 0 khi IDLE ?? xung ??u tiên chính xác tuy?t ??i)
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            clk_cnt <= 8'd0;
        end else if (state == S_IDLE) begin
            clk_cnt <= 8'd0;
        end else if (tick_1us) begin
            clk_cnt <= 8'd0;
        end else begin
            clk_cnt <= clk_cnt + 8'd1;
        end
    end

    // FSM chính
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state    <= S_IDLE;
            us_cnt   <= 10'd0;
            dq_t     <= 1'b1;   // Th? n?i bus
            done     <= 1'b0;
            presence <= 1'b0;
            rx_bit   <= 1'b0;
            tx_bit_r <= 1'b0;
        end else begin
            done <= 1'b0; // M?c ??nh ch? b?t 1 chu k? khi hoàn t?t

            case (state)
                S_IDLE: begin
                    dq_t <= 1'b1;
                    if (start) begin
                        tx_bit_r <= tx_bit;
                        case (cmd)
                            CMD_RESET: begin
                                state  <= S_RST_LOW;
                                dq_t   <= 1'b0; // Kéo th?p bus
                                us_cnt <= T_RST_LOW - 10'd1;
                            end
                            CMD_WRITE_BIT: begin
                                state  <= S_WR_LOW;
                                dq_t   <= 1'b0;
                                us_cnt <= (tx_bit ? T_WR1_LOW : T_WR0_LOW) - 10'd1;
                            end
                            CMD_READ_BIT: begin
                                state  <= S_RD_LOW;
                                dq_t   <= 1'b0;
                                us_cnt <= T_RD_LOW - 10'd1;
                            end
                            default: state <= S_IDLE;
                        endcase
                    end
                end

                // --- RESET & PRESENCE ---
                S_RST_LOW: begin
                    dq_t <= 1'b0;
                    if (tick_1us) begin
                        if (us_cnt == 10'd0) begin
                            state  <= S_RST_WAIT;
                            dq_t   <= 1'b1; // Th? n?i ch? Slave kéo th?p
                            us_cnt <= T_RST_WAIT - 10'd1;
                        end else begin
                            us_cnt <= us_cnt - 10'd1;
                        end
                    end
                end

                S_RST_WAIT: begin
                    dq_t <= 1'b1;
                    if (tick_1us) begin
                        if (us_cnt == 10'd0) begin
                            presence <= ~dq_sync; // DQ=0 ngh?a là có Slave!
                            state    <= S_RST_REC;
                            us_cnt   <= T_RST_REC - 10'd1;
                        end else begin
                            us_cnt <= us_cnt - 10'd1;
                        end
                    end
                end

                S_RST_REC: begin
                    dq_t <= 1'b1;
                    if (tick_1us) begin
                        if (us_cnt == 10'd0) begin
                            state <= S_IDLE;
                            done  <= 1'b1;
                        end else begin
                            us_cnt <= us_cnt - 10'd1;
                        end
                    end
                end

                // --- WRITE BIT ---
                S_WR_LOW: begin
                    dq_t <= 1'b0;
                    if (tick_1us) begin
                        if (us_cnt == 10'd0) begin
                            state  <= S_WR_REC;
                            dq_t   <= 1'b1;
                            us_cnt <= (tx_bit_r ? T_WR1_REC : T_WR0_REC) - 10'd1;
                        end else begin
                            us_cnt <= us_cnt - 10'd1;
                        end
                    end
                end

                S_WR_REC: begin
                    dq_t <= 1'b1;
                    if (tick_1us) begin
                        if (us_cnt == 10'd0) begin
                            state <= S_IDLE;
                            done  <= 1'b1;
                        end else begin
                            us_cnt <= us_cnt - 10'd1;
                        end
                    end
                end

                // --- READ BIT ---
                S_RD_LOW: begin
                    dq_t <= 1'b0;
                    if (tick_1us) begin
                        if (us_cnt == 10'd0) begin
                            state  <= S_RD_WAIT;
                            dq_t   <= 1'b1;
                            us_cnt <= T_RD_WAIT - 10'd1;
                        end else begin
                            us_cnt <= us_cnt - 10'd1;
                        end
                    end
                end

                S_RD_WAIT: begin
                    dq_t <= 1'b1;
                    if (tick_1us) begin
                        if (us_cnt == 10'd0) begin
                            rx_bit <= dq_sync; // L?y m?u d? li?u t? Slave
                            state  <= S_RD_REC;
                            us_cnt <= T_RD_REC - 10'd1;
                        end else begin
                            us_cnt <= us_cnt - 10'd1;
                        end
                    end
                end

                S_RD_REC: begin
                    dq_t <= 1'b1;
                    if (tick_1us) begin
                        if (us_cnt == 10'd0) begin
                            state <= S_IDLE;
                            done  <= 1'b1;
                        end else begin
                            us_cnt <= us_cnt - 10'd1;
                        end
                    end
                end

                default: state <= S_IDLE;
            endcase
        end
    end

endmodule