// The std::os::linux syscall primitive on x32: syscall with the x32 bit in
// the number, 64-bit registers under a 32-bit long; preadv2 takes its
// offset in one register.
// proof_program.k makes one call through each shape of it and ends in an
// error path whose -EBADF the shim normalizes; pair_program.k passes offsets
// above 4 GiB through pread64, pwrite64, lseek, ftruncate, fallocate, mmap
// and preadv2. Both run where lit can execute x86_64-linux-muslx32 programs,
// and are built and linked everywhere else.

// PROOF: hi
// PAIR: pair ok

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, sysroot-x86_64-linux-muslx32
// The builtin library assumes 8-byte pointers on x86_64 (its static_asserts
// fail for x32), so no Kairo program builds for x32, and kcc cannot validate an
// x32 sysroot either: x32's constants oracle and kos/linux.hh layout check are
// here, not in consts_oracle.k and layout.k.
// XFAIL: *
// RUN: rm -f %t.proof %t.pair
// RUN: %kairo %S/proof_program.k --target=x86_64-linux-muslx32 -o %t.proof
// RUN: %kairo %S/pair_program.k --target=x86_64-linux-muslx32 -o %t.pair
// RUN: %if run-x86_64-linux-muslx32 %{ %t.proof | %FileCheck %s --check-prefix=PROOF %}
// RUN: %if run-x86_64-linux-muslx32 %{ %t.pair | %FileCheck %s --check-prefix=PAIR %}
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: python3 %S/../../../../Scripts/std_os_consts.py oracle %S/../../../../Lib/std/os/linux/consts.k -o %t.d/oracle.cpp
// RUN: %kairo %S/../../../../Lib/std/os/linux/consts.k --type-check-only --target x86_64-linux-muslx32 --emit-headers %t.d/x86_64-linux-muslx32
// RUN: %kcc --target=x86_64-linux-muslx32 -std=c++20 -fsyntax-only -I %t.d/x86_64-linux-muslx32 -I %S/../../../../Lib/std/os/include %t.d/oracle.cpp
// RUN: echo '#include "kos/linux.hh"' > %t.d/layout.cpp
// RUN: %kcc --target=x86_64-linux-muslx32 -std=c++20 -fsyntax-only -Werror -I %S/../../../../Lib/std/os/include %t.d/layout.cpp
