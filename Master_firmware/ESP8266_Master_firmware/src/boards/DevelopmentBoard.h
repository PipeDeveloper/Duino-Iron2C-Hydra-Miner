#pragma once
#include <Arduino.h>

namespace Board {
constexpr bool showDxLabels = true;
constexpr int ledGpio = LED_BUILTIN; // D1 mini GPIO2, NodeMCU core selects GPIO2 or GPIO16.
constexpr bool ledActiveLow = true;
}
