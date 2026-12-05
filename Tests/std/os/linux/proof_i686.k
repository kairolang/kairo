// The std::os::linux syscall primitive on i686: int $0x80, the sixth
// argument through the stack into ebp; 64-bit offsets as unaligned register
// pairs.
// proof_program.k makes one call through each shape of it and ends in an
// error path whose -EBADF the shim normalizes; pair_program.k passes offsets
// above 4 GiB through pread64, pwrite64, lseek, ftruncate, fallocate, mmap
// and preadv2. Both run where lit can execute i686-linux-musl programs, and
// are built and linked everywhere else.

// PROOF: hi
// PAIR: pair ok

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-i686-linux-musl
// RUN: rm -f %t.proof %t.pair
// RUN: %kairo %S/proof_program.k --target=i686-linux-musl -o %t.proof
// RUN: %kairo %S/pair_program.k --target=i686-linux-musl -o %t.pair
// RUN: %if run-i686-linux-musl %{ %t.proof | %FileCheck %s --check-prefix=PROOF %}
// RUN: %if run-i686-linux-musl %{ %t.pair | %FileCheck %s --check-prefix=PAIR %}
