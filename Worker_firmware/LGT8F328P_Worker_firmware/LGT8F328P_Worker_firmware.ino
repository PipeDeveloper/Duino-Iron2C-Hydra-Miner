// LGT8F328P worker. Match the build clock to the actual oscillator configuration.
// Keep duco_hash_lgt.S and Worker.cpp in this directory; remove legacy duco_hash.cpp,
// sha1_rounds.S and sha1_delta.S when upgrading from an earlier layout.
#include "Worker.h"

void setup() { initWorker(); }
void loop() { serviceWorker(); }
