#pragma once
#include "../Sources/SerialBridge.h"
#include <stdint.h>
#include <stddef.h>

const char *start_pty(void);
void send_tests(void);
int check_tx(void);
void hangup_pty(void);

// One complete group, in wire order. Returns zero on invalid input.
size_t reference_batch(uint8_t *out, size_t capacity, int v4, int pitch_first,
                       int powered, double seconds);
