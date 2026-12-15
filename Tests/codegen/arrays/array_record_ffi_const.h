#pragma once
/* Corpus for array_record_ffi_const_run.k: pointers to const arrays, as a
 * result, a parameter and a field. */
const int (*ca_rows(void))[2];
const int (*ca_planes(void))[2][2];
int ca_sum(const int (*p)[2]);
struct CaHeld {
    const int (*row)[2];
};
struct CaHeld ca_held(void);
