#include <Arduino.h>

HardwareSerial FPGA_UART(2);

#define BAUD_RATE 115200

#define FPGA_RX_PIN 16
#define FPGA_TX_PIN 17

void setup() {

    // Laptop communication over USB CDC
    Serial.begin(BAUD_RATE);

    // FPGA communication over UART2
    FPGA_UART.begin(
        BAUD_RATE,
        SERIAL_8N1,
        FPGA_RX_PIN,
        FPGA_TX_PIN
    );
}

void loop() {

    // Laptop -> FPGA
    while (Serial.available()) {
        FPGA_UART.write(Serial.read());
    }

    // FPGA -> Laptop
    while (FPGA_UART.available()) {
        Serial.write(FPGA_UART.read());
    }
}