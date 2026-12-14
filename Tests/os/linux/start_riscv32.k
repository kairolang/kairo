// start.hh as the process entry on riscv32: gp loaded from __global_pointer$,
// s0 and ra zeroed.
// start_program.k is built with no prelude, std, os layer or C runtime
// (the explicit bare flags) and _start as the entry, so it
// links no C runtime and no C library. _start must be the file's entry and
// the file must name no interpreter. Where lit can execute riscv32-linux-musl
// programs it runs with two arguments and a one-entry environment.

// ELF: start address: 0x[[ENTRY:[0-9a-f]+]]
// ELF-NOT: INTERP
// ELF: [[ENTRY]] W _start

// OUT: start 3 two OS_START=yes
// OUT-NEXT: exit 42

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-riscv32-linux-musl, llvm-objdump, llvm-nm
// RUN: rm -f %t
// RUN: %kairo %S/start_program.k --target=riscv32-linux-musl --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs -fno-exceptions --entry=_start --ffi-include=%S/../../../Lib/os/include -o %t
// RUN: { %objdump -f %t; %objdump -p %t; %nm %t; } | %FileCheck %s --check-prefix=ELF
// RUN: %if run-riscv32-linux-musl %{ { env -i OS_START=yes %t one two; echo "exit $?"; } | %FileCheck %s --check-prefix=OUT %}
