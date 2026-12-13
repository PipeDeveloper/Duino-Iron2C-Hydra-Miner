// ATmega328P worker. Match the build clock to the actual oscillator and fuses.
#include "Worker.h"
void setup() { initWorker(); }
void loop() { serviceWorker(); }
