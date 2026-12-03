#pragma once
#ifndef FSS_GUARD
#error "guarded.h is read after good_g.h, in its own list's parse"
#endif
static inline int guarded_val(void) { return 5; }
