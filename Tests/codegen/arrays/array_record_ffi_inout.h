/* Corpus for array_record_ffi_inout_run.k: C++ declaration of a function the
 * Kairo test defines, with an `@inout` pointer to an array. */
#pragma once
void ari_set(int (*&p)[2], int (*q)[2]);
