#pragma once
#ifdef __cplusplus
extern "C" {
#endif
#ifndef SHARED_DEFINED
#define SHARED_DEFINED
inline int shared_fn(int x) { return x + 1; }
typedef int shared_int;
struct shared_pair { int a; int b; };
struct shared_opaque;
enum shared_enum { SHARED_ONE = 1, SHARED_TWO = 2 };
inline int shared_var = 5;
#ifdef __cplusplus
extern "C++" {
namespace shared_ns { inline int in_ns(int x) { return x; } }
template <typename T> struct shared_box { T v; };
}
#endif
#endif
inline int only_second(void) { return 1; }
#ifdef __cplusplus
}
#endif
