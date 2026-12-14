/* Corpus for array_record_ffi_fnvalue_run.k: a function the Kairo test
 * declares without a body. */
int arv_sum(int (*p)[2]) { return (*p)[0] + (*p)[1]; }
