// The std::os::linux syscall primitive on mipsel (o32): syscall, a positive
// errno with a3 set, arguments 5 and 6 on the stack; 64-bit offsets as
// register pairs on an even slot.
// proof_program.k makes one call through each shape of it and ends in an
// error path whose -EBADF the shim normalizes; pair_program.k passes offsets
// above 4 GiB through pread64, pwrite64, lseek, ftruncate, fallocate, mmap
// and preadv2. Both run where lit can execute mipsel-linux-musl programs,
// and are built and linked everywhere else.

// PROOF: hi
// PAIR: pair ok

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-mipsel-linux-musl
// RUN: rm -f %t.proof %t.pair
// RUN: %kairo %S/proof_program.k --target=mipsel-linux-musl -o %t.proof
// RUN: %kairo %S/pair_program.k --target=mipsel-linux-musl -o %t.pair
// RUN: %if run-mipsel-linux-musl %{ %t.proof | %FileCheck %s --check-prefix=PROOF %}
// RUN: %if run-mipsel-linux-musl %{ %t.pair | %FileCheck %s --check-prefix=PAIR %}
