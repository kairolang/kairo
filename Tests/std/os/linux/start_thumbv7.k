// kos/start.hh as the process entry on thumbv7: a Thumb function, so e_entry has
// bit 0 set and the kernel enters in Thumb state.
// start_program.k is built --freestanding with _start as the entry, so it
// links no C runtime and no C library. _start must be the file's entry and
// the file must name no interpreter. Where lit can execute thumbv7-linux-musl
// programs it runs with two arguments and a one-entry environment.

// ELF: start address: 0x[[#%.8x,ENTRY:]]
// ELF-NOT: INTERP
// ELF: [[#%.8x,ENTRY-1]] W _start

// OUT: start 3 two KOS_START=yes
// OUT-NEXT: exit 42

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-thumbv7-linux-musl, llvm-objdump, llvm-nm
// --freestanding does not look up a sysroot built on first use, so the
// root the target's ordinary build uses is passed by hand.
// RUN: rm -f %t
// RUN: %kairo %S/start_program.k --target=thumbv7-linux-musl --freestanding --entry=_start --sysroot="$(%kairo %S/start_program.k --target=thumbv7-linux-musl --print-dirs | sed -n 's/^sysroot: *\([^ ]*\).*/\1/p')" --ffi-include=%S/../../../../Lib/std/os/include -o %t
// RUN: { %objdump -f %t; %objdump -p %t; %nm %t; } | %FileCheck %s --check-prefix=ELF
// RUN: %if run-thumbv7-linux-musl %{ { env -i KOS_START=yes %t one two; echo "exit $?"; } | %FileCheck %s --check-prefix=OUT %}
