#pragma once
/* Code that runs when the program loads. */
static void setup(void) __attribute__((constructor));
static void setup(void) {}
