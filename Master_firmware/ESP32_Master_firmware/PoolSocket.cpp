#include "PoolSocket.h"
#include <lwip/sockets.h>
#include <fcntl.h>
#include <unistd.h>
#include <errno.h>
#include <string.h>

namespace {
bool retryLater() { return errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR; }
}

void PoolSocket::reset() {
  if (fd >= 0) ::close(fd);
  fd = -1;
  rxSize = txOffset = txSize = 0;
  connecting = complete = failed = peerClosed = false;
}

bool PoolSocket::begin(const IPAddress &ip, uint16_t port) {
  reset();
  fd = ::socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
  if (fd < 0) return false;
  if (fcntl(fd, F_SETFL, O_NONBLOCK) < 0) { reset(); return false; }
  int enabled = 1;
  setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &enabled, sizeof(enabled));
  sockaddr_in target{};
  target.sin_len = sizeof(target);
  target.sin_family = AF_INET;
  target.sin_port = htons(port);
  target.sin_addr.s_addr = static_cast<uint32_t>(ip);
  if (::connect(fd, reinterpret_cast<sockaddr *>(&target), sizeof(target)) != 0) {
    if (errno != EINPROGRESS) { reset(); return false; }
    connecting = true;
  }
  return true;
}

bool PoolSocket::sendText(const char *text) {
  const size_t len = strlen(text);
  if (fd < 0 || failed || peerClosed || txSize || !len || len > sizeof(tx)) return false;
  memcpy(tx, text, len);
  txOffset = 0;
  txSize = len;
  return true;
}

void PoolSocket::service() {
  if (fd < 0 || failed || peerClosed) return;
  if (connecting) {
    fd_set writable;
    FD_ZERO(&writable);
    FD_SET(fd, &writable);
    timeval timeout{};
    const int ready = select(fd + 1, nullptr, &writable, nullptr, &timeout);
    if (ready < 0) { failed = !retryLater(); return; }
    if (!ready) return;
    int error = 0;
    socklen_t len = sizeof(error);
    if (getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &len) != 0 || error) { failed = true; return; }
    connecting = false;
  }
  if (txSize) {
    const int n = ::send(fd, tx + txOffset, txSize - txOffset, 0);
    if (n < 0) { failed = !retryLater(); return; }
    if (!n) { failed = true; return; }
    txOffset += n;
    if (txOffset == txSize) txOffset = txSize = 0;
  }
  if (complete) return;
  char chunk[96];
  const int n = ::recv(fd, chunk, sizeof(chunk), 0);
  if (n < 0) { failed = !retryLater(); return; }
  if (!n) { peerClosed = true; complete = rxSize != 0; return; }
  lastByte = millis();
  for (int i = 0; i < n; ++i) {
    const char c = chunk[i];
    if (c == '\r') continue;
    if (c == '\n') { if (rxSize) complete = true; continue; }
    if (!c || complete || rxSize + 1 >= sizeof(rx)) { failed = true; return; }
    rx[rxSize++] = c;
  }
}

char *PoolSocket::takeLine() {
  // Some nodes omit LF. Allow a short idle interval after the last received byte.
  if (!rxSize || (!complete && millis() - lastByte < 250)) return nullptr;
  rx[rxSize] = 0;
  rxSize = 0;
  complete = false;
  return rx;
}
