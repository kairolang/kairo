/* A stand-in for an object a Kairo compiler wrote, with what the test asks
   for: NUMBER, the ABI number record (magic, kind 3, the number, the facts), a
   C++ object's that includes a .k with HOST, a byte short with CUT; ALLOC,
   the global-allocator record, which an object without a number can have too,
   with -DALLOC=2 that of an object that sets the allocator;
   CACHE, the object cache's record as a compiler with no ABI number writes it.
   Each is in the section the compiler puts it in. With EMBED they are plain
   data instead, as in an object that carries a Kairo program's bytes. */
#if defined(EMBED)
#define SECTION(name) __attribute__((used))
#else
#define SECTION(name) __attribute__((used, section(name)))
#endif
#if defined(NOTE_SECTION)
#elif defined(__APPLE__)
#define NOTE_SECTION "__DATA,__kairo_abi"
#else
#define NOTE_SECTION "__kairo_abi"
#endif
#if defined(__APPLE__)
#define CACHE_SECTION "__DWARF,__cache,regular,debug"
#elif defined(_WIN32)
#define CACHE_SECTION ".kcache"
#else
#define CACHE_SECTION ".kairo.cache"
#endif
#if defined(CUT)
SECTION(NOTE_SECTION) static const unsigned char kairo_abi_number[7] = {0x7f, 'K', 'A', 'B', 'I', 3, NUMBER};
#elif defined(NUMBER)
#if defined(HOST)
#define FACTS 2
#elif defined(ALLOC)
#define FACTS 5
#else
#define FACTS 1
#endif
SECTION(NOTE_SECTION) static const unsigned char kairo_abi_number[8] = {0x7f, 'K', 'A', 'B', 'I', 3, NUMBER, FACTS};
#endif
#ifdef ALLOC
SECTION(NOTE_SECTION) static const unsigned char kairo_abi_alloc[7] = {0x7f, 'K', 'A', 'B', 'I', 2, ALLOC};
#endif
#ifdef CACHE
SECTION(CACHE_SECTION) static const char cache[] = "kairo-cache-record\nschema 5\nF 0\nend\n";
#endif
int FN(void) { return 0; }
