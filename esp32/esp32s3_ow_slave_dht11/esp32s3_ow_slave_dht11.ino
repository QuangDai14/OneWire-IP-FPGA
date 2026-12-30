#include <Arduino.h>
#include "driver/gpio.h"
#include "soc/gpio_reg.h"

#define OW_PIN    4
#define OW_MASK   (1UL << OW_PIN)
#define DHT_PIN   5

static portMUX_TYPE ow_mux = portMUX_INITIALIZER_UNLOCKED;
static uint32_t cycles_per_us = 240;

static uint8_t rom_code[8] = {0x28, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x00};
static uint8_t scratchpad[9] = {0x90, 0x01, 0x3C, 0x46, 0x7F, 0xFF, 0x0C, 0x10, 0x00};

static volatile bool need_temp_update = false;
static volatile uint8_t last_cmd = 0;
static volatile bool got_activity = false;
static uint32_t last_dht_ms = 0;
static float    dht_temp = 25.0f;
static uint8_t  dht_hum  = 60;

static inline uint32_t get_ccount() {
    uint32_t c;
    __asm__ __volatile__("rsr %0, ccount" : "=a"(c));
    return c;
}

static inline void delay_us_exact(uint32_t us) {
    uint32_t start = get_ccount();
    uint32_t ticks = us * cycles_per_us;
    while ((uint32_t)(get_ccount() - start) < ticks) {}
}

static inline void ow_pull_low() { REG_WRITE(GPIO_OUT_W1TC_REG, OW_MASK); }
static inline void ow_release()  { REG_WRITE(GPIO_OUT_W1TS_REG, OW_MASK); }
static inline int  ow_read()     { return (REG_READ(GPIO_IN_REG) >> OW_PIN) & 1; }

static inline int dht_read_pin() { return (REG_READ(GPIO_IN_REG) >> DHT_PIN) & 1; }

static bool dht_wait_level(int level, uint32_t timeout_us) {
    uint32_t start = get_ccount();
    uint32_t limit = timeout_us * cycles_per_us;
    while (dht_read_pin() != level) {
        if ((uint32_t)(get_ccount() - start) > limit) return false;
    }
    return true;
}

static uint8_t ow_crc8(const uint8_t *data, int len) {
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

static bool read_dht11(float &temp_out, uint8_t &hum_out) {
    uint8_t d[5] = {0, 0, 0, 0, 0};

    pinMode(DHT_PIN, OUTPUT);
    digitalWrite(DHT_PIN, LOW);
    delay(20);

    portENTER_CRITICAL(&ow_mux);
    digitalWrite(DHT_PIN, HIGH);
    delay_us_exact(30);
    pinMode(DHT_PIN, INPUT_PULLUP);

    bool ok = true;
    if (!dht_wait_level(0, 150)) ok = false;
    if (ok && !dht_wait_level(1, 150)) ok = false;
    if (ok && !dht_wait_level(0, 150)) ok = false;

    for (int i = 0; ok && i < 40; i++) {
        if (!dht_wait_level(1, 120)) { ok = false; break; }
        uint32_t t_hi = get_ccount();
        if (!dht_wait_level(0, 120)) { ok = false; break; }
        uint32_t hi_us = (uint32_t)(get_ccount() - t_hi) / cycles_per_us;

        d[i / 8] <<= 1;
        if (hi_us > 45) d[i / 8] |= 1;
    }
    portEXIT_CRITICAL(&ow_mux);

    if (!ok) return false;
    if (((uint8_t)(d[0] + d[1] + d[2] + d[3])) != d[4]) return false;

    hum_out  = d[0];
    temp_out = (float)d[2] + ((d[3] < 10) ? (d[3] * 0.1f) : 0.0f);
    return true;
}

static void update_from_dht11(bool force) {
    uint32_t now = millis();
    if (!force && (now - last_dht_ms < 1500)) return;
    last_dht_ms = now;

    float t;
    uint8_t h;
    if (read_dht11(t, h)) {
        dht_temp = t;
        dht_hum  = h;
        int16_t raw = (int16_t)(dht_temp * 16.0f + 0.5f);
        scratchpad[0] = (uint8_t)(raw & 0xFF);
        scratchpad[1] = (uint8_t)((raw >> 8) & 0xFF);
        scratchpad[2] = dht_hum;
        scratchpad[8] = ow_crc8(scratchpad, 8);
        Serial.printf("[DHT11] OK -> Temp=%.1f C, Hum=%u%%\r\n", dht_temp, dht_hum);
    } else {
        Serial.println("[DHT11] Read failed (kiem tra day GPIO 5 / VCC / GND)");
    }
}

static bool wait_level(int level, uint32_t timeout_us) {
    uint32_t start = get_ccount();
    uint32_t limit = timeout_us * cycles_per_us;
    while (ow_read() != level) {
        if ((uint32_t)(get_ccount() - start) > limit) return false;
    }
    return true;
}

static bool rx_byte(uint8_t &out_byte) {
    uint8_t val = 0;
    for (int i = 0; i < 8; i++) {
        if (!wait_level(0, 1500)) return false;
        delay_us_exact(25);
        if (ow_read()) val |= (1U << i);
        if (!wait_level(1, 200)) return false;
    }
    out_byte = val;
    return true;
}

static bool tx_byte(uint8_t data) {
    for (int i = 0; i < 8; i++) {
        if (!wait_level(0, 1500)) return false;
        if (((data >> i) & 1U) == 0) {
            ow_pull_low();
            delay_us_exact(30);
            ow_release();
            delay_us_exact(5);
        } else {
            delay_us_exact(30);
        }
        if (!wait_level(1, 200)) return false;
    }
    return true;
}

static void handle_transaction() {
    delay_us_exact(25);
    ow_pull_low();
    delay_us_exact(120);
    ow_release();

    uint8_t rom_cmd = 0;
    if (!rx_byte(rom_cmd)) return;

    last_cmd = rom_cmd;
    got_activity = true;

    if (rom_cmd == 0x33) {
        for (int i = 0; i < 8; i++) {
            if (!tx_byte(rom_code[i])) return;
        }
    } else if (rom_cmd == 0xCC) {
        uint8_t func_cmd = 0;
        if (!rx_byte(func_cmd)) return;
        last_cmd = func_cmd;

        if (func_cmd == 0x44) {
            need_temp_update = true;
        } else if (func_cmd == 0xBE) {
            for (int i = 0; i < 9; i++) {
                if (!tx_byte(scratchpad[i])) return;
            }
        }
    }
}

void setup() {
    Serial.begin(115200);
    cycles_per_us = ESP.getCpuFreqMHz();

    pinMode(DHT_PIN, INPUT_PULLUP);
    rom_code[7] = ow_crc8(rom_code, 7);

    gpio_config_t io_conf = {};
    io_conf.pin_bit_mask = (1ULL << OW_PIN);
    io_conf.mode         = GPIO_MODE_INPUT_OUTPUT_OD;
    io_conf.pull_up_en   = GPIO_PULLUP_ENABLE;
    io_conf.pull_down_en = GPIO_PULLDOWN_DISABLE;
    io_conf.intr_type    = GPIO_INTR_DISABLE;
    gpio_config(&io_conf);
    ow_release();

    delay(1200);
    update_from_dht11(true);
    Serial.println("=== ESP32-S3 (DHT11 GPIO5 -> 1-Wire Slave GPIO4) Ready ===");
}

void loop() {
    if (need_temp_update) {
        need_temp_update = false;
        update_from_dht11(false);
    }

    if (got_activity) {
        got_activity = false;
        Serial.printf("[1-Wire] Cmd 0x%02X | Send Temp=%.1f C, Hum=%u%%\r\n",
                      last_cmd, dht_temp, dht_hum);
    }

    if (ow_read() == 0) {
        uint32_t t0 = get_ccount();
        while (ow_read() == 0) {
            if ((uint32_t)(get_ccount() - t0) > 2000U * cycles_per_us) return;
        }
        uint32_t low_us = (uint32_t)(get_ccount() - t0) / cycles_per_us;
        if (low_us >= 350 && low_us <= 1200) {
            portENTER_CRITICAL(&ow_mux);
            handle_transaction();
            portEXIT_CRITICAL(&ow_mux);
        }
    }
}
