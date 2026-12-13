#pragma once
// Public defaults. Enter Wi-Fi and Duino-Coin settings in the web panel.
// On first boot, join I2C Hydra Miner and open http://192.168.4.1/settings
constexpr char WIFI_SSID[] = "";
constexpr char WIFI_PASSWORD[] = "";
constexpr char DUCO_USERNAME[] = "";
constexpr char MINING_KEY[] = "None"; // Use a mining key only. Never enter a wallet password.
constexpr char RIG_NAME[] = "I2C-Hydra";
// Native bus GPIOs shared by all supported ESP8266 boards. General Settings can override them.
constexpr uint8_t GPIO_SDA = 4, GPIO_SCL = 5;
constexpr bool validI2cPin(uint32_t gpio) {
  return gpio == 5 || gpio == 4 || gpio == 14 || gpio == 12 || gpio == 13; // D1, D2, D5, D6, D7
}
constexpr bool validI2cPins(uint32_t sda, uint32_t scl) {
  return sda != scl && validI2cPin(sda) && validI2cPin(scl);
}
static_assert(validI2cPins(GPIO_SDA, GPIO_SCL), "Select two distinct supported I2C GPIOs");
// Reference rate used only to select the initial job profile.
constexpr float INITIAL_ATMEGA8_HPS = 710.0f;
constexpr uint32_t I2C_HZ = 100000;
constexpr uint8_t DEFAULT_WORKER_COUNT = 12; // Default slot count on a new board or when migrating a 12-slot file.
static_assert(DEFAULT_WORKER_COUNT >= 1 && DEFAULT_WORKER_COUNT <= 36, "Select 1 to 36 workers");
// Optional host and TCP port returned by getPool.
// An empty host enables automatic selection over HTTPS.
constexpr char MANUAL_POOL_HOST[] = "";
constexpr uint16_t MANUAL_POOL_PORT = 0;
