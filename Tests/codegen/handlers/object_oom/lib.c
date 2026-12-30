/* A shared library for shared.k: a Kairo ABI record of code compiled without
 * __KAIRO_OOM_HANDLER_SET__ (a number record: ABI 1, facts 1, without 8), and an
 * oom_retry of its own. */

#ifdef __APPLE__
#define SECTION "__DATA,__kairo_abi"
#else
#define SECTION "__kairo_abi"
#endif

#ifdef _WIN32
#define EXPORT __declspec(dllexport)
int DllMainCRTStartup(void *i, unsigned r, void *p) { return 1; }
#else
#define EXPORT
#endif

__attribute__((used, section(SECTION))) static const unsigned char record[] = {0x7f, 'K', 'A', 'B', 'I', 3, 1, 1};

EXPORT int lib_make(void) { return 41; }

EXPORT void retry(void) __asm__("_ZN7builtin9alloc_raw9oom_retryEmm");
void retry(void) {}
