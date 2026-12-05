// kos/start.hh as the process entry on powerpc64le (ELFv2): the TOC pointer
// derived from r12, a 32-byte frame with a zero back chain.
// start_program.k is built --freestanding with _start as the entry, so it
// links no C runtime and no C library. _start must be the file's entry and
// the file must name no interpreter. Where lit can execute powerpc64le-linux-musl
// programs it runs with two arguments and a one-entry environment.

// ELF: start address: 0x[[ENTRY:[0-9a-f]+]]
// ELF-NOT: INTERP
// ELF: [[ENTRY]] W _start

// OUT: start 3 two KOS_START=yes
// OUT-NEXT: exit 42

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-powerpc64le-linux-musl, llvm-objdump, llvm-nm
// --freestanding does not look up a sysroot built on first use, so the
// root the target's ordinary build uses is passed by hand.
// RUN: rm -f %t
// RUN: %kairo %S/start_program.k --target=powerpc64le-linux-musl --freestanding --entry=_start --sysroot="$(%kairo %S/start_program.k --target=powerpc64le-linux-musl --print-dirs | sed -n 's/^sysroot: *\([^ ]*\).*/\1/p')" --ffi-include=%S/../../../../Lib/std/os/include -o %t
// RUN: { %objdump -f %t; %objdump -p %t; %nm %t; } | %FileCheck %s --check-prefix=ELF
// RUN: %if run-powerpc64le-linux-musl %{ { env -i KOS_START=yes %t one two; echo "exit $?"; } | %FileCheck %s --check-prefix=OUT %}
