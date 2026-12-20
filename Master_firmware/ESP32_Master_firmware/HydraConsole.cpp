#include "HydraConsole.h"
#include "Config.h"
#include "Panel.h"
#include <time.h>
#include <esp_random.h>

namespace {
// A 40-byte record includes the numeric summary fields.
struct ConsoleEvent {
  uint32_t timestamp, uptime, acceptedShares, rejectedShares, duration, arg1, arg2, arg3;
  float hps;
  uint8_t eventType, worker;
};
constexpr uint8_t eventCapacity = 64, eventsPerRead = 16;
ConsoleEvent eventHistory[eventCapacity]{};
uint32_t lastIndex, currentSessionId;
// Workers often report identical reasons, so share the text in RAM.
constexpr uint8_t maxEventDetails = 4;
char eventDetails[maxEventDetails][88]{};
uint32_t lastDetail;

uint32_t storeEventDetail(const char *jobProfile, const char *reasonText) {
  char messageText[sizeof(eventDetails[0])];
  int n = snprintf(messageText, sizeof(messageText), "Profile %s · %s", jobProfile,
                   reasonText && *reasonText ? reasonText : "BAD without a reason");
  if (n < 0) return 0;
  if (size_t(n) >= sizeof(messageText)) {
    size_t endTime = sizeof(messageText) - 4;
    while (endTime && (uint8_t(messageText[endTime]) & 0xC0) == 0x80) --endTime;
    memcpy(messageText + endTime, "...", 4);
  }
  for (uint8_t i = 0; i < maxEventDetails && i < lastDetail; ++i) {
    const uint32_t id = lastDetail - i;
    if (strcmp(eventDetails[(id - 1) % maxEventDetails], messageText) == 0) return id;
  }
  strcpy(eventDetails[lastDetail % maxEventDetails], messageText);
  return ++lastDetail;
}

const char *readEventDetail(uint32_t id) {
  if (!id || lastDetail - id >= maxEventDetails) return "Details no longer available";
  return eventDetails[(id - 1) % maxEventDetails];
}

void appendEvent(ConsoleEvent e) {
  if (!currentSessionId) currentSessionId = esp_random() | 1U;
  time_t t = time(nullptr);
  e.timestamp = t >= 1700000000 ? uint32_t(t) : 0;
  eventHistory[lastIndex % eventCapacity] = e;
  ++lastIndex;
}
}
void logShare(ShareEvent statusValue, uint8_t worker, uint32_t acceptedShares, uint32_t rejectedShares,
                 uint32_t computeMicros, float hps, uint32_t jobDifficulty, uint32_t replyMs, uint32_t uptime,
                 const char *jobProfile, const char *reasonText) {
  uint32_t eventDetail = statusValue == ShareEvent::Rejected ? storeEventDetail(jobProfile, reasonText) : 0;
  appendEvent({0, uptime, acceptedShares, rejectedShares, computeMicros, jobDifficulty, replyMs, eventDetail, hps, uint8_t(statusValue), worker});
}
void logSummary(uint8_t detectedCount, uint32_t acceptedShares, uint32_t rejectedShares, float hps,
                   uint32_t periodMs, uint32_t deliveries, uint32_t blocksFound, uint32_t uptime) {
  appendEvent({0, uptime, acceptedShares, rejectedShares, periodMs, deliveries, ESP.getFreeHeap(), blocksFound, hps, 0, detectedCount});
}
bool readConsole(String &out, uint32_t since, uint32_t sessionId) {
  if (!currentSessionId) currentSessionId = esp_random() | 1U;
  const uint32_t oldestIndex = lastIndex > eventCapacity ? lastIndex - eventCapacity : 0;
  if (sessionId != currentSessionId || since > lastIndex) since = 0;
  const bool missedEvents = since < oldestIndex;
  if (missedEvents) since = oldestIndex;
  const uint32_t n = (lastIndex - since > eventsPerRead) ? eventsPerRead : lastIndex - since;
  char textLine[180];
  if (!out.reserve(140 + n * 112)) return false;
  snprintf(textLine, sizeof(textLine), "{\"sesion\":%lu,\"cursor\":%lu,\"mas\":%u,\"salto\":%u,\"eventos\":[",
           (unsigned long)currentSessionId, (unsigned long)(since + n), unsigned(since+n != lastIndex), unsigned(missedEvents));
  if (!out.concat(textLine)) return false;
  for (uint32_t i = 0; i < n; ++i) {
    const ConsoleEvent &e = eventHistory[(since + i) % eventCapacity];
    int w = snprintf(textLine, sizeof(textLine), "%s[%u,%lu,%lu,%u,%lu,%lu,%lu,%.2f,%lu,%lu,%lu",
      i ? "," : "", unsigned(e.eventType), (unsigned long)e.timestamp, (unsigned long)e.uptime, unsigned(e.worker),
      (unsigned long)e.acceptedShares, (unsigned long)e.rejectedShares, (unsigned long)e.duration, e.hps,
      (unsigned long)e.arg1, (unsigned long)e.arg2, (unsigned long)(e.eventType == 0 ? e.arg3 : 0));
    if (w < 0 || size_t(w) >= sizeof(textLine) || !out.concat(textLine)) return false;
    if (e.eventType == uint8_t(ShareEvent::Rejected) &&
        (!out.concat(',') || !appendQuoted(out, readEventDetail(e.arg3)))) return false;
    if (!out.concat(']')) return false;
  }
  return out.concat("]}");
}
