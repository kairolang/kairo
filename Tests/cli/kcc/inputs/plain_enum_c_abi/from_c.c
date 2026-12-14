/* C has no Kairo enum: it passes and reads the underlying integer. */
unsigned kabi_shade(unsigned char c);
unsigned char kabi_pick(unsigned char c);

int from_c(void) { return (int)kabi_shade(2) + (int)kabi_pick(1); }
