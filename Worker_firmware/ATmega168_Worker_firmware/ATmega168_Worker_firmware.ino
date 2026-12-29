// MiniCore ATmega168 / ATmega168A / ATmega168P / ATmega168PA worker.
// Match the build clock (16 MHz external or 8 MHz internal) to the actual oscillator and fuses.
#include "Worker.h"
void setup() { initWorker(); }
void loop() { serviceWorker(); }
