/* Corpus for array_record_ffi_imported_fn_run.k: the definitions. */
static int data[2] = {3, 4};
int arm_sum(int (*p)[2]) { return (*p)[0] + (*p)[1]; }
int (*arm_pick(int (*p)[2], int own))[2] { return own ? &data : p; }
unsigned long long arm_wide(const unsigned long long (*p)[2]) { return (*p)[1]; }
int arm_call(int (*cb)(int (*)[2])) { return cb(&data); }
int arm_is_sum(int (*cb)(int (*)[2])) { return cb == arm_sum; }
