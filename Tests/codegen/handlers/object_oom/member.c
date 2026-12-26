/* For shared.k: an object that calls oom_retry (RETRIES) or defines it
 * (DEFINES). NUMBER gives it a Kairo number record of that ABI and those FACTS,
 * of which 8 says __KAIRO_OOM_HANDLER_SET__ was on. */

#ifdef NUMBER
__attribute__((used, section("__kairo_abi"))) static const unsigned char record[] = {0x7f, 'K', 'A', 'B', 'I', 3, NUMBER, FACTS};
#endif

void retry(void) __asm__("_ZN7builtin9alloc_raw9oom_retryEmm");

#ifdef DEFINES
void retry(void) {}
#endif

#ifdef RETRIES
void call_retry(void) { retry(); }
#endif

int FN(void) { return 0; }
