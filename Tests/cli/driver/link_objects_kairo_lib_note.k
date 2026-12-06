fn main() -> i32 {
    var s: string = "hi"
    return s.size() as i32 + 3
}

// --- lit wiring -----------------------------------------------------------
// A kairo link of objects alone takes builtin, std and the runtime only under
// --kairo-lib (kcc passes it on every link). Without it the link fails on
// their undefined symbols, and the first one carries one note naming the
// flag. A link with no Kairo object gets no such note.
//
// REQUIRES: default-sysroot, kcc
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: env KAIRO_NO_CACHE=0 %kairo %s -c -o %t.d/q.o
// RUN: { env KAIRO_NO_CACHE=0 %kairo %t.d/q.o -o %t.d/bare.exe 2>&1 || true; } | %FileCheck %s --check-prefix=BARE
// RUN: rm -f %t.d/lib.exe
// RUN: env KAIRO_NO_CACHE=0 %kairo %t.d/q.o --kairo-lib -o %t.d/lib.exe 2>&1 | %FileCheck %s --check-prefix=LIB --allow-empty
// RUN: %t.d/lib.exe; test $? -eq 5
// RUN: rm -f %t.d/kcc.exe
// RUN: env KAIRO_NO_CACHE=0 %kcc %t.d/q.o -o %t.d/kcc.exe 2>&1 | %FileCheck %s --check-prefix=LIB --allow-empty
// RUN: %t.d/kcc.exe; test $? -eq 5
//
// A C object with an undefined symbol of its own: no Kairo object, no note.
// RUN: printf 'int missing_fn(void);\nint main(void) { return missing_fn(); }\n' > %t.d/c.c
// RUN: env KAIRO_NO_CACHE=0 %kairo %t.d/c.c -c -o %t.d/c.o
// RUN: { env KAIRO_NO_CACHE=0 %kairo %t.d/c.o -o %t.d/c.exe 2>&1 || true; } | %FileCheck %s --check-prefix=PLAIN

// BARE: error [L002E]: undefined symbol:
// BARE: note [I900N]: objects built from Kairo need builtin, std and the runtime: pass --kairo-lib
// BARE-NOT: pass --kairo-lib

// LIB-NOT: error
// LIB-NOT: pass --kairo-lib

// PLAIN: error [L002E]: undefined symbol: missing_fn
// PLAIN-NOT: pass --kairo-lib
