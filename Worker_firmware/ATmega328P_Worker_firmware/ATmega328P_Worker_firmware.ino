// ATmega328 family, Uno R3 and classic Nano sketch wrapper.
// Keep worker_twi.S and duco_hash_mega328.S in this directory.
// worker_twi.S provides the strong main() entry point and hardware ISRs,
// bypassing Arduino init() so Timer0 stays stopped for private scratch use
// (TCNT0, OCR0A, OCR0B) and running the foreground loop under the private
// assembly register convention. Including Worker.h here validates Config.h,
// Bus.h and duco_hash.h static assertions during Arduino IDE / CLI builds;
// setup() and loop() remain unreferenced once main() resolves from worker_twi.S.
#include "Worker.h"

void setup() { initWorker(); }
void loop() { serviceWorker(); }
