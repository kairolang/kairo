#pragma once

static inline __attribute__((pure)) int c_pure(int x) { return x + 1; }

__attribute__((warn_unused_result)) static inline int c_warns(int x) { return x; }
