/* Corpus for array_record_ffi_import_run.k: pointers to arrays as a C
 * function's result and as a struct field. */
#pragma once
static int arf_data[2] = {3, 4};
struct arf_holder { int (*p)[2]; int n; };
static inline int (*arf_get(void))[2] { return &arf_data; }
static inline int arf_sum(struct arf_holder *h) { return (*h->p)[0] + (*h->p)[1]; }
static inline int arf_first(int (*p)[2]) { return (*p)[0]; }
