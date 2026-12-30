#ifndef ONEWIRE_H
#define ONEWIRE_H

#include <stdint.h>

#define OW_REG_CTRL    0x00
#define OW_REG_STATUS  0x04
#define OW_REG_TX      0x08
#define OW_REG_RX      0x0C

#define OW_CMD_RESET   0x0
#define OW_CMD_WR_BIT  0x1
#define OW_CMD_RD_BIT  0x2
#define OW_CTRL_START  (1U << 3)

#define OW_ST_BUSY     (1U << 0)
#define OW_ST_DONE     (1U << 1)
#define OW_ST_PRESENCE (1U << 2)
#define OW_ST_LINE     (1U << 3)

uint8_t ow_line_level(uint32_t base);
uint8_t ow_reset(uint32_t base);
void    ow_write_bit(uint32_t base, uint8_t bit);
uint8_t ow_read_bit(uint32_t base);
void    ow_write_byte(uint32_t base, uint8_t data);
uint8_t ow_read_byte(uint32_t base);
uint8_t ow_crc8(const uint8_t *data, int len);

#endif
