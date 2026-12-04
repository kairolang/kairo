// A global with default visibility: a PIE compile reaches it with a PC32
// relocation, which a shared object can't hold.
int native_shared_counter = 0;

extern "C" int native_shared_bump() { return ++native_shared_counter; }
