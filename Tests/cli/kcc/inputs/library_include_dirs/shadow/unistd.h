#include_next <unistd.h>
#include <stdio.h>
// std::io's flush calls fflush in a header that includes this one
#define fflush(p) (fputs("[shadowed]", stdout), (fflush)(p))
