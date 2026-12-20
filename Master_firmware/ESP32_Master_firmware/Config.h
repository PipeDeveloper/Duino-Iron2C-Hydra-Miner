#pragma once
#include "src/boards/BoardProfile.h"
// Public defaults. Enter Wi-Fi and Duino-Coin settings in the web panel.
// On first boot, join I2C Hydra Miner and open http://192.168.4.1/settings
constexpr char WIFI_SSID[] = "";
constexpr char WIFI_PASSWORD[] = "";
constexpr char DUCO_USERNAME[] = "";
constexpr char MINING_KEY[] = "None"; // Use a mining key only. Never enter a wallet password.
constexpr char RIG_NAME[] = "I2C-Hydra";
// Allowed pins and factory defaults come from the selected hardware profile.
constexpr uint8_t GPIO_SDA = Board::defaultSda, GPIO_SCL = Board::defaultScl;
constexpr bool validI2cPins(uint32_t sda, uint32_t scl) {
  return sda != scl && Board::allows(sda) && Board::allows(scl);
}
static_assert(validI2cPins(GPIO_SDA, GPIO_SCL), "Invalid default I2C pins");
// Reference rate used only to select the initial job profile.
constexpr float INITIAL_ATMEGA8_HPS = 710.0f;
constexpr uint32_t I2C_HZ = 100000;
constexpr uint8_t DEFAULT_WORKER_COUNT = 12; // Default slot count on a new controller.
static_assert(DEFAULT_WORKER_COUNT >= 1 && DEFAULT_WORKER_COUNT <= 36, "Select 1 to 36 workers");
// Optional host and TCP port returned by getPool.
// An empty host enables automatic selection over HTTPS.
constexpr char MANUAL_POOL_HOST[] = "";
constexpr uint16_t MANUAL_POOL_PORT = 0;
