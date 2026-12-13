// MiniCore ATmega8. Match the build clock to the actual oscillator and fuses.
#include "Worker.h"
void setup() { initWorker(); }
void loop() { serviceWorker(); }
