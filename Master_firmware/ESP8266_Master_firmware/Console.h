#pragma once
#include <Arduino.h>
enum class ShareEvent : uint8_t { Accepted = 1, Rejected, Block };
void logShare(ShareEvent statusValue, uint8_t worker, uint32_t acceptedShares, uint32_t rejectedShares,
                 uint32_t computeMicros, float hps, uint32_t jobDifficulty, uint32_t replyMs, uint32_t uptime,
                 const char *jobProfile, const char *reasonText);
void logSummary(uint8_t detectedCount, uint32_t acceptedShares, uint32_t rejectedShares, float hps,
                   uint32_t periodMs, uint32_t deliveries, uint32_t blocksFound, uint32_t uptime);
bool readConsole(String &out, uint32_t since, uint32_t sessionId);
