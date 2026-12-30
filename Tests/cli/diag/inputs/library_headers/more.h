#ifndef KAIRO_TEST_MORE
#define KAIRO_TEST_MORE
#define KAIRO_TEST_LOCAL(name) int name
inline int kairo_test_more(int read, int not_read) { return read; }
#ifdef KAIRO_TEST_BROKEN
inline int kairo_test_broken() { return no_such_name; }
#endif
#endif
