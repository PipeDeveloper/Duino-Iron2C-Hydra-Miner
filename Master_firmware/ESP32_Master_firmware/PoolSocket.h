#pragma once
#include <Arduino.h>
#include <IPAddress.h>
#include <sdkconfig.h>

// Leave descriptors and TCP control blocks available for HTTP, mDNS and the selector.
namespace PoolLimits {
constexpr unsigned sockets = CONFIG_LWIP_MAX_SOCKETS;
constexpr unsigned pcbs = CONFIG_LWIP_MAX_ACTIVE_TCP;
constexpr unsigned available = sockets < pcbs ? sockets : pcbs;
constexpr unsigned sessions = available > 4 ? available - 4 : 1;
}

class PoolSocket {
public:
  bool begin(const IPAddress &ip, uint16_t port);
  void reset();
  void service();
  bool bad() const { return failed || (peerClosed && !rxSize); }
  bool active() const { return fd >= 0; }
  bool sendText(const char *text);
  char *takeLine();
private:
  int fd = -1;
  bool connecting = false, failed = false, peerClosed = false, complete = false;
  uint32_t lastByte = 0;
  char rx[192], tx[160];
  size_t rxSize = 0, txOffset = 0, txSize = 0;
};
