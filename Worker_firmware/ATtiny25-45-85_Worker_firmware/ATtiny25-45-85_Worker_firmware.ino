// ATtiny25 / ATtiny45 / ATtiny85 Hydra I2C v1 worker (+ ATmega328P simavr_check).
#include "Worker.h"
void setup() { initWorker(); }
void loop() { serviceWorker(); }
