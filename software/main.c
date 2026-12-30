#include <stdio.h>
#include "xparameters.h"
#include "xil_printf.h"
#include "sleep.h"
#include "onewire.h"

#ifdef XPAR_ONEWIRE_IP_0_S00_AXI_BASEADDR
#define OW_BASE XPAR_ONEWIRE_IP_0_S00_AXI_BASEADDR
#else
#define OW_BASE XPAR_ONEWIRE_IP_0_BASEADDR
#endif

int main(void) {
    xil_printf("\r\n=== 1-Wire Master IP Demo (Arty A7-35T <-> ESP32-S3/DHT11) ===\r\n");

    // 1. Kiem tra muc logic day DQ khi ranh
    xil_printf("Idle DQ line level: %d\r\n", ow_line_level(OW_BASE));
    if (ow_line_level(OW_BASE) == 0) {
        xil_printf("[WARN] Day DQ dang o muc 0! Kiem tra tro pull-up!\r\n");
    }

    // 2. Doc ROM 64-bit cua 1-Wire Slave
    if (ow_reset(OW_BASE)) {
        uint8_t rom[8];
        ow_write_byte(OW_BASE, 0x33); // Lenh READ ROM
        for (int i = 0; i < 8; i++) rom[i] = ow_read_byte(OW_BASE);

        uint8_t crc = ow_crc8(rom, 7);
        xil_printf("ROM ID: ");
        for (int i = 0; i < 8; i++) xil_printf("%02X ", rom[i]);
        xil_printf("| CRC: %s\r\n", (crc == rom[7]) ? "OK" : "FAIL");
    } else {
        xil_printf("Khong phat hien thiet bi 1-Wire!\r\n");
    }

    // 3. Vong lap doc nhiet do & do am moi 1 giay
    while (1) {
        if (!ow_reset(OW_BASE)) {
            xil_printf("No device detected! (Idle line=%d)\r\n", ow_line_level(OW_BASE));
            sleep(1);
            continue;
        }

        ow_write_byte(OW_BASE, 0xCC); // SKIP ROM
        ow_write_byte(OW_BASE, 0x44); // CONVERT T

        usleep(750000); // Cho chuyen doi 750ms

        if (!ow_reset(OW_BASE)) continue;
        ow_write_byte(OW_BASE, 0xCC); // SKIP ROM
        ow_write_byte(OW_BASE, 0xBE); // READ SCRATCHPAD

        uint8_t sp[9];
        for (int i = 0; i < 9; i++) sp[i] = ow_read_byte(OW_BASE);

        uint8_t crc = ow_crc8(sp, 8);
        int16_t raw = (int16_t)((sp[1] << 8) | sp[0]);
        int temp_x100 = (raw * 100) / 16;
        int whole = temp_x100 / 100;
        int frac  = (temp_x100 < 0 ? -temp_x100 : temp_x100) % 100;

        xil_printf("Temp = %s%d.%02d C | Hum = %d%% | CRC: %s\r\n",
                   (temp_x100 < 0 && whole == 0) ? "-" : "",
                   whole, frac,
                   (int)sp[2],
                   (crc == sp[8]) ? "OK" : "FAIL");

        sleep(1);
    }

    return 0;
}
