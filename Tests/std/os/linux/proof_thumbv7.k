// The std::os::linux syscall primitive on thumbv7 (EABI, Thumb-2): svc 0
// with the number swapped into r7, the frame pointer, for the trap alone.
// proof_program.k makes one call through each shape of it and ends in an
// error path whose -EBADF the shim normalizes; pair_program.k passes offsets
// above 4 GiB through pread64, pwrite64, lseek, ftruncate, fallocate, mmap
// and preadv2. Both run where lit can execute thumbv7-linux-musl programs,
// and are built and linked everywhere else.

// PROOF: hi
// PAIR: pair ok

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-thumbv7-linux-musl
// RUN: rm -f %t.proof %t.pair
// RUN: %kairo %S/proof_program.k --target=thumbv7-linux-musl -o %t.proof
// RUN: %kairo %S/pair_program.k --target=thumbv7-linux-musl -o %t.pair
// RUN: %if run-thumbv7-linux-musl %{ %t.proof | %FileCheck %s --check-prefix=PROOF %}
// RUN: %if run-thumbv7-linux-musl %{ %t.pair | %FileCheck %s --check-prefix=PAIR %}
