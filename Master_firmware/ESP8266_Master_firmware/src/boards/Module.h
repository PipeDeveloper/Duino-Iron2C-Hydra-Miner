#pragma once
#include <Arduino.h>

namespace Board {
constexpr bool showDxLabels = false;
// For a custom carrier use its native GPIO (-1 if absent) and electrical polarity.
constexpr int ledGpio = LED_BUILTIN;
constexpr bool ledActiveLow = true;
}
