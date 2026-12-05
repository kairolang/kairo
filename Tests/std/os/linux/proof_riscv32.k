// The std::os::linux syscall primitive on riscv32: ecall, the number in a7;
// 64-bit offsets as unaligned register pairs; time64 calls only.
// proof_program.k makes one call through each shape of it and ends in an
// error path whose -EBADF the shim normalizes; pair_program.k passes offsets
// above 4 GiB through pread64, pwrite64, lseek, ftruncate, fallocate, mmap
// and preadv2. Both run where lit can execute riscv32-linux-musl programs,
// and are built and linked everywhere else.

// PROOF: hi
// PAIR: pair ok

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-riscv32-linux-musl
// RUN: rm -f %t.proof %t.pair
// RUN: %kairo %S/proof_program.k --target=riscv32-linux-musl -o %t.proof
// RUN: %kairo %S/pair_program.k --target=riscv32-linux-musl -o %t.pair
// RUN: %if run-riscv32-linux-musl %{ %t.proof | %FileCheck %s --check-prefix=PROOF %}
// RUN: %if run-riscv32-linux-musl %{ %t.pair | %FileCheck %s --check-prefix=PAIR %}
