/* Corpus for array_record_ffi_assign_run.k: C and C++ declarations of the
 * functions the Kairo test defines, and a C struct with such a pointer. */
#pragma once
struct ara_cell { int (*p)[2]; };
int ara_last(int (*p)[2], int (*q)[2]);
int ara_walk(int (*p)[2], struct ara_cell *c);
void ara_set(int (*&p)[2], int (*q)[2]);
static inline int ara_call(void) {
    static int d[2] = {3, 4};
    static int e[2] = {5, 6};
    return ara_last(&d, &e);
}
