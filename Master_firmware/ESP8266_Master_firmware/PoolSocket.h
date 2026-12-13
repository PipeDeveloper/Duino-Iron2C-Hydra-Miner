#pragma once
#include <Arduino.h>
#include <memory>
#include <new>
#include <ESP8266WiFi.h>
#include <lwip/tcp.h>
#include <lwip/pbuf.h>

// One outstanding request per session. Callbacks only receive data or state.
// lwIP tcp_connect and tcp_write let other workers continue running.
class PoolSocket {
  tcp_pcb *pcb = nullptr;
  static constexpr size_t eventCapacity = 192;
  std::unique_ptr<char[]> input; // Allocated only during the TCP session.
  uint16_t used = 0;
  bool ended = false, failed = false, online = false;
  uint32_t lastByte = 0;
  static err_t onConnect(void *arg, tcp_pcb *, err_t err) {
    auto &s = *static_cast<PoolSocket *>(arg);
    s.online = err == ERR_OK; s.failed = !s.online;
    return ERR_OK;
  }
  static void onError(void *arg, err_t) {
    auto &s = *static_cast<PoolSocket *>(arg);
    s.pcb = nullptr; s.failed = true; s.online = false; s.input.reset(); s.used = 0;
  }
  static err_t onReceive(void *arg, tcp_pcb *p, pbuf *buf, err_t err) {
    auto &s = *static_cast<PoolSocket *>(arg);
    if (!buf) { s.failed = true; return ERR_OK; }
    if (err != ERR_OK) s.failed = true;
    for (pbuf *part = buf; part; part = part->next) {
      const char *bytes = static_cast<const char *>(part->payload);
      for (uint16_t i = 0; i < part->len; ++i) {
        char c = bytes[i];
        if (c == '\r') continue;
        if (c == '\n') { if (s.used) s.ended = true; continue; }
        if (s.ended || !c || s.used + 1U >= eventCapacity) { s.failed = true; continue; }
        s.input[s.used++] = c;
      }
    }
    s.lastByte = millis(); tcp_recved(p, buf->tot_len); pbuf_free(buf);
    return ERR_OK;
  }
public:
  bool begin(const IPAddress &ip, uint16_t port) {
    reset();
    input.reset(new (std::nothrow) char[eventCapacity]);
    if (!input) return false;
    pcb = tcp_new();
    if (!pcb) { input.reset(); return false; }
    tcp_arg(pcb, this); tcp_err(pcb, onError); tcp_recv(pcb, onReceive);
    tcp_nagle_disable(pcb);
    if (tcp_connect(pcb, static_cast<const ip_addr_t *>(ip), port, onConnect) != ERR_OK) {
      reset(); return false;
    }
    return true;
  }
  void reset() {
    if (pcb) {
      tcp_arg(pcb, nullptr); tcp_err(pcb, nullptr); tcp_recv(pcb, nullptr);
      tcp_abort(pcb); pcb = nullptr;
    }
    input.reset();
    used = 0; ended = false; failed = false; online = false;
  }
  bool bad() const { return failed; }
  bool active() const { return pcb != nullptr; }
  bool sendText(const char *text) {
    if (!online || !pcb) return false;
    const size_t n = strlen(text);
    if (n > tcp_sndbuf(pcb) || tcp_write(pcb, text, n, TCP_WRITE_FLAG_COPY) != ERR_OK) return false;
    tcp_output(pcb); // Bytes are already in the TCP queue.
    return true;
  }
  // The official client accepts replies without LF. Use an idle timeout for
  // older nodes and serialize exchanges to keep replies separate.
  char *takeLine() {
    if (!used || (!ended && millis() - lastByte < 250)) return nullptr;
    input[used] = 0; used = 0; ended = false; return input.get();
  }
};
