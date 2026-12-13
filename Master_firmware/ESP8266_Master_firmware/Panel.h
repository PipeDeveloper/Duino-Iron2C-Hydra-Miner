#pragma once
#include <Arduino.h>

void initPanel();
void servicePanel(bool stationUp, bool apUp);
bool appendQuoted(String &out, const char *text);
using PanelChunk = void (*)(const String &);
bool buildPanelJson(String &output, bool allSlots, PanelChunk flush);
