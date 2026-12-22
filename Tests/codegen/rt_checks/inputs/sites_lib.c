/* A shared library with a panic site table. -DLIB=n: its sites are n*100+1
 * and n*100+2 in "libn.k". The empty records widen each walk. */
#include "sites.h"

#define STR_(x) #x
#define STR(x) STR_(x)

static const site recs[512] = {
    {LIB * 100 + 1, LIB, 1, "lib" STR(LIB) ".k"},
    {LIB * 100 + 2, LIB, 2, "lib" STR(LIB) ".k"},
};

UNIT_TABLE(recs)
