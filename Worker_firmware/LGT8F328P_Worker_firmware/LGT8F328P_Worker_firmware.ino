// LGT8F328P worker. Match the build clock to the actual oscillator configuration.
#include "Worker.h"
void setup() { initWorker(); }
void loop() { serviceWorker(); }
