#include "onewire.h"
#include "xil_io.h"

static void ow_wait_idle(uint32_t base) {
    while (Xil_In32(base + OW_REG_STATUS) & OW_ST_BUSY) {
    }
}

uint8_t ow_line_level(uint32_t base) {
    return (Xil_In32(base + OW_REG_STATUS) & OW_ST_LINE) ? 1 : 0;
}

uint8_t ow_reset(uint32_t base) {
    ow_wait_idle(base);
    Xil_Out32(base + OW_REG_CTRL, OW_CMD_RESET | OW_CTRL_START);
    ow_wait_idle(base);
    return (Xil_In32(base + OW_REG_STATUS) & OW_ST_PRESENCE) ? 1 : 0;
}

void ow_write_bit(uint32_t base, uint8_t bit) {
    ow_wait_idle(base);
    Xil_Out32(base + OW_REG_TX, bit & 0x1);
    Xil_Out32(base + OW_REG_CTRL, OW_CMD_WR_BIT | OW_CTRL_START);
    ow_wait_idle(base);
}

uint8_t ow_read_bit(uint32_t base) {
    ow_wait_idle(base);
    Xil_Out32(base + OW_REG_CTRL, OW_CMD_RD_BIT | OW_CTRL_START);
    ow_wait_idle(base);
    return (uint8_t)(Xil_In32(base + OW_REG_RX) & 0x1);
}

void ow_write_byte(uint32_t base, uint8_t data) {
    for (int i = 0; i < 8; i++) {
        ow_write_bit(base, (data >> i) & 0x1);
    }
}

uint8_t ow_read_byte(uint32_t base) {
    uint8_t data = 0;
    for (int i = 0; i < 8; i++) {
        if (ow_read_bit(base)) {
            data |= (1U << i);
        }
    }
    return data;
}

uint8_t ow_crc8(const uint8_t *data, int len) {
    uint8_t crc = 0;
    for (int i = 0; i < len; i++) {
        uint8_t inbyte = data[i];
        for (int j = 0; j < 8; j++) {
            uint8_t mix = (crc ^ inbyte) & 0x01;
            crc >>= 1;
            if (mix) crc ^= 0x8C;
            inbyte >>= 1;
        }
    }
    return crc;
}
