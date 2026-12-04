// Each C scalar type under a name of its own, so the importer maps it as it
// maps any C type (by width, signedness and format on the target).
#include <stddef.h>
#include <stdint.h>

typedef signed char ka_schar;
typedef unsigned char ka_uchar;
typedef short ka_short;
typedef unsigned short ka_ushort;
typedef int ka_int;
typedef unsigned int ka_uint;
typedef long ka_long;
typedef unsigned long ka_ulong;
typedef long long ka_longlong;
typedef unsigned long long ka_ulonglong;
typedef float ka_float;
typedef double ka_double;
typedef long double ka_longdouble;
typedef size_t ka_size;
typedef ptrdiff_t ka_ptrdiff;
typedef intptr_t ka_intptr;
typedef uintptr_t ka_uintptr;
