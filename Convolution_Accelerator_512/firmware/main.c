#include <stdint.h>

// 512x512 version. The accelerator writes the result in place, and the
// RESULT window (0x0020_0000) maps onto the same RAM, so result byte k is
// RESULT[k] exactly as before.
#define IMAGE_WIDTH 512u
#define IMAGE_HEIGHT 512u
#define IMAGE_BYTES (IMAGE_WIDTH * IMAGE_HEIGHT)
#define RESULT_WIDTH (IMAGE_WIDTH - 2u)
#define RESULT_HEIGHT (IMAGE_HEIGHT - 2u)
#define RESULT_BYTES (RESULT_WIDTH * RESULT_HEIGHT)

#define ACCEL ((volatile uint32_t *)0x00300000u)
#define UART  ((volatile uint32_t *)0x00400000u)
#define IMAGE ((volatile uint8_t  *)0x00100000u)
#define RESULT ((volatile uint8_t *)0x00200000u)

enum { UART_DATA = 0, UART_STATUS = 1 };
enum { UART_RX_AVAILABLE = 1, UART_TX_READY = 2 };
enum { CTRL_START = 0x30/4, REG_STATUS = 0x34/4, REG_SHIFT = 0x24/4 };

static uint8_t uart_read_byte(void) {
    while (!(UART[UART_STATUS] & UART_RX_AVAILABLE)) { }
    return (uint8_t)UART[UART_DATA];
}

static void uart_write_byte(uint8_t value) {
    while (!(UART[UART_STATUS] & UART_TX_READY)) { }
    UART[UART_DATA] = (uint32_t)value;
}

int main(void) {
    // Host protocol: 0xA5, 9 signed kernel bytes, 1 shift, 262,144 pixels.
    // Output: 0x5A on success or 0xEE on accelerator error; then 260,100 bytes.
    for (;;) {
        uint8_t marker = uart_read_byte();
        if (marker != 0xA5u) continue;

        for (uint32_t i=0; i<9u; i++) {
            int8_t weight = (int8_t)uart_read_byte();
            ACCEL[i] = (uint32_t)(int32_t)weight;
        }
        ACCEL[REG_SHIFT] = (uint32_t)(uart_read_byte() & 31u);

        for (uint32_t i=0; i<IMAGE_BYTES; i++) {
            IMAGE[i] = uart_read_byte();
        }

        ACCEL[CTRL_START] = 1u;
        while (!(ACCEL[REG_STATUS] & 2u)) { }
        if (ACCEL[REG_STATUS] & 4u) {
            uart_write_byte(0xEE);
            continue;
        }

        uart_write_byte(0x5A);
        for (uint32_t i=0; i<RESULT_BYTES; i++) {
            uart_write_byte(RESULT[i]);
        }
    }
}
