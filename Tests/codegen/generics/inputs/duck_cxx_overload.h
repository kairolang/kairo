#pragma once

// Plain overloads, no templates: which one a call takes is decided by the
// argument's type alone.
inline int pick(int) { return 1; }
inline int pick(double) { return 2; }
inline int pick(const char *) { return 3; }

namespace ovl {
inline int which(long) { return 10; }
inline int which(float) { return 20; }
}
