#pragma once
#ifdef __cplusplus
extern "C" {
#endif
typedef int (*shared_cb)(int);
static inline int shared_apply(shared_cb f, int x) { return f(x); }
#ifdef __cplusplus
}
#endif
