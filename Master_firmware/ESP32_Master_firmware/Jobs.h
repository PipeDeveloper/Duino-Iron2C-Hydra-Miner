#pragma once
#include <stdint.h>
#include <string.h>
#include "Bus.h"
inline int hexDigit(char c) {
  if (c >= '0' && c <= '9') return c - '0';
  if (c >= 'a' && c <= 'f') return c - 'a' + 10;
  if (c >= 'A' && c <= 'F') return c - 'A' + 10;
  return -1;
}
inline bool decodeJob(char *line, uint8_t *target, uint32_t &limit) {
  const size_t n = strlen(line);
  if (n < 83 || line[40] != ',' || line[81] != ',') return false;
  for (uint8_t i = 0; i < 40; ++i) if (hexDigit(line[i]) < 0) return false;
  for (uint8_t i = 0; i < 20; ++i) {
    int hi = hexDigit(line[41 + i * 2]), lo = hexDigit(line[42 + i * 2]);
    if (hi < 0 || lo < 0) return false;
    target[i] = uint8_t((hi << 4) | lo);
  }
  uint32_t diff = 0;
  for (size_t i = 82; i < n; ++i) {
    if (line[i] == ',' && i > 82) break; // Additional node fields are optional.
    if (line[i] < '0' || line[i] > '9') return false;
    diff = diff * 10 + (line[i] - '0');
    if (diff > Bus::maxNonce / 100) return false;
  }
  limit = diff * 100;
  return true;
}
