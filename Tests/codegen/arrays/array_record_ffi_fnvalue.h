/* Corpus for array_record_ffi_fnvalue_run.k: C declarations of functions
 * that the Kairo test declares too, taken as fn values, and a C caller that
 * takes a callback with a pointer to an array. */
#pragma once
int arv_sum(int (*p)[2]);
int (*arv_pick(int (*p)[2]))[2];
static inline int arv_call(int (*cb)(int (*)[2])) {
    static int d[2] = {5, 6};
    return cb(&d);
}
