#ifdef INCLUDES_KAIRO
#include "over.k"
using over::over_width;
#else
extern "C" int over_width(void);
#endif
extern "C" int printf(const char *, ...);

int main() { printf("width %d\n", over_width()); }
