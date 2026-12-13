/* Corpus for array_record_ffi_decl_run.k: C declarations of functions that
 * the Kairo test declares too, with pointers to arrays. */
#pragma once
int ard_first(int (*p)[2]);
int ard_sum(int (*p)[2]);
int (*ard_pick(int (*p)[2]))[2];
static inline int ard_call(void) {
    static int d[2] = {5, 6};
    return ard_sum(&d) + (*ard_pick(&d))[1];
}
