/* Corpus for array_record_ffi_imported_fn_run.k: functions over pointers to
 * arrays, one of an integer 64-bit Linux spells `unsigned long`, and a
 * caller that takes one of them back. */
#pragma once
int arm_sum(int (*p)[2]);
int (*arm_pick(int (*p)[2], int own))[2];
unsigned long long arm_wide(const unsigned long long (*p)[2]);
int arm_call(int (*cb)(int (*)[2]));
int arm_is_sum(int (*cb)(int (*)[2]));
