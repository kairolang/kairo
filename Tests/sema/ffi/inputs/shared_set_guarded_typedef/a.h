#pragma once
#ifndef MYBOOL_DEFINED
#define MYBOOL_DEFINED
typedef int my_bool;
#endif
int a_base = 4;
static inline int a_val(void) { return a_base; }
