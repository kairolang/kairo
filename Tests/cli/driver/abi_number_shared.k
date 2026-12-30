// A shared library with another ABI number, or with none, is refused when the
// program's Kairo code and the library's are mixed: the program takes a Kairo
// function or variable from it, or the two both have one, and the loader gives the
// library the program's. A library that shows its C functions alone links.

ffi "c++" import "inputs/abi_shared.hh"

fn main() -> i32 {
    return c_total(4) - 5
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang, sysroot-x86_64-linux-gnu, run-x86_64-linux-gnu
// DEFINE: %{cxx} = %clang_c --target=x86_64-linux-gnu -fPIC -c %S/inputs/abi_shared.cpp
// DEFINE: %{so} = %clang_c --target=x86_64-linux-gnu -shared -nostdlib -fuse-ld=lld
// DEFINE: %{link} = %kairo --target=x86_64-linux-gnu --cache-dir %t.d/k
// RUN: rm -rf %t.d && mkdir -p %t.d/lib
// RUN: %{cxx} -DNUMBER=255 -DMANGLED -o %t.d/new.o
// RUN: %{cxx} -DNOTICES -DMANGLED -DLIBRARY -o %t.d/old.o
// RUN: %{cxx} -DALLOC -DMANGLED -DLIBRARY -o %t.d/alloc.o
// RUN: %{cxx} -DNOTICES -DALLOC -DMANGLED -o %t.d/heap.o
// RUN: %{cxx} -DNUMBER=255 -DBOTH -o %t.d/both.o
// RUN: %{cxx} -DMANGLED -DBOTH -o %t.d/plain.o
// RUN: %{so} %t.d/new.o -o %t.d/lib/libnew.so
// RUN: %{so} %t.d/old.o -o %t.d/lib/libold.so
// RUN: %{so} %t.d/alloc.o -o %t.d/lib/liballoc.so
// RUN: %{so} %t.d/heap.o -o %t.d/lib/libheap.so
// RUN: %{so} %t.d/both.o -o %t.d/lib/libboth.so
// RUN: %{so} %t.d/plain.o -o %t.d/lib/libplain.so
// RUN: %{link} %S/inputs/other_unit.k %t.d/plain.o --shared -o %t.d/lib/libsame.so

// The C function alone, and a library that nothing is called of, by its path and
// through -l. Such a link prints nothing.
// RUN: %{link} %s %t.d/lib/libnew.so -o %t.d/c.exe > %t.d/c.txt 2>&1
// RUN: %t.d/c.exe
// RUN: test ! -s %t.d/c.txt
// RUN: %{link} %s %t.d/lib/libold.so -o %t.d/c-old.exe
// RUN: %t.d/c-old.exe
// RUN: %{link} %S/inputs/abi_shared_call.k %t.d/lib/libsame.so %t.d/lib/libnew.so -o %t.d/unused.exe
// RUN: %t.d/unused.exe
// RUN: %{link} %S/inputs/abi_shared_call.k %t.d/lib/libsame.so -L %t.d/lib -l new -o %t.d/unused-l.exe
// RUN: env LD_LIBRARY_PATH=%t.d/lib %t.d/unused-l.exe

// The Kairo function: no program is left, an older one neither.
// RUN: cp %t.d/c.exe %t.d/new.exe
// RUN: { %{link} %S/inputs/abi_shared_call.k %t.d/lib/libnew.so -o %t.d/new.exe 2>&1 || true; } | %FileCheck %s --check-prefix=NEW
// NEW: error [L008E]: this compiler builds for Kairo ABI {{[0-9]+}}, but [[A:[^ ]*libnew[.]so]] was built for Kairo ABI 255; use the compiler that built [[A]]
// RUN: test ! -e %t.d/new.exe
// RUN: { %{link} %S/inputs/abi_shared_call.k -L %t.d/lib -l new -o %t.d/new.exe 2>&1 || true; } | %FileCheck %s --check-prefix=NEW
// RUN: test ! -e %t.d/new.exe
// RUN: { %{link} %S/inputs/abi_shared_call.k %t.d/lib/libold.so -o %t.d/old.exe 2>&1 || true; } | %FileCheck %s --check-prefix=OLD
// OLD: error [L008E]: [[A:[^ ]*libold[.]so]] was built by a Kairo compiler that records no ABI number, but this compiler builds for Kairo ABI {{[0-9]+}}; rebuild [[A]] with this compiler
// RUN: { %{link} %S/inputs/abi_shared_call.k %t.d/lib/liballoc.so -o %t.d/old.exe 2>&1 || true; } | %FileCheck %s --check-prefix=ALLOC
// ALLOC: error [L008E]: [[A:[^ ]*liballoc[.]so]] was built by a Kairo compiler that records no ABI number, but this compiler builds for Kairo ABI {{[0-9]+}}; rebuild [[A]] with this compiler
// RUN: test ! -e %t.d/old.exe

// Of two libraries with the function, the program takes the first one's.
// RUN: { %{link} %S/inputs/abi_shared_call.k %t.d/lib/libnew.so %t.d/lib/libsame.so -o %t.d/first.exe 2>&1 || true; } | %FileCheck %s --check-prefix=NEW
// RUN: test ! -e %t.d/first.exe

// The variable. C++ code at a fixed address makes the linker put a copy of it in
// the program, which the library uses too.
// RUN: { %{link} %S/inputs/abi_shared_count.k %t.d/lib/libnew.so -o %t.d/count.exe 2>&1 || true; } | %FileCheck %s --check-prefix=NEW
// RUN: test ! -e %t.d/count.exe
// RUN: %clang_c --target=x86_64-linux-gnu -fno-pic -fno-pie -c %S/inputs/abi_shared.cpp -DNUMBER=254 -DPROGRAM=8 -o %t.d/fixed.o
// RUN: { %{link} %t.d/fixed.o %t.d/lib/libnew.so -fno-pie -o %t.d/count.exe 2>&1 || true; } | %FileCheck %s --check-prefix=COPY
// COPY: error [L008E]: [[A:[^ ]*fixed[.]o]] was built for Kairo ABI 254, but {{[^ ]*}}libnew.so for Kairo ABI 255; rebuild [[A]]
// RUN: test ! -e %t.d/count.exe

// A function that both have: the program calls the library's C function alone.
// RUN: { %{link} %S/inputs/abi_shared_both.k %t.d/lib/libboth.so -o %t.d/both.exe 2>&1 || true; } | %FileCheck %s --check-prefix=BOTH
// BOTH: error [L008E]: this compiler builds for Kairo ABI {{[0-9]+}}, but [[A:[^ ]*libboth[.]so]] was built for Kairo ABI 255; use the compiler that built [[A]]
// RUN: test ! -e %t.d/both.exe
// A library that keeps its copy to itself links.
// RUN: %{cxx} -DNUMBER=255 -DBOTH -fvisibility-inlines-hidden -o %t.d/hidden.o
// RUN: %{so} %t.d/hidden.o -o %t.d/lib/libhidden.so
// RUN: %{link} %S/inputs/abi_shared_both.k %t.d/lib/libhidden.so -o %t.d/hidden.exe
// RUN: %t.d/hidden.exe
// So does one that the linker leaves out, since the program takes nothing from it.
// One that it leaves in is refused under each name the program can have for it.
// RUN: %{cxx} -DNUMBER=254 -DPROGRAM=4 -o %t.d/own.o
// RUN: %{link} %t.d/own.o --ld-flags=--as-needed %t.d/lib/libboth.so -o %t.d/dropped.exe
// RUN: %t.d/dropped.exe
// RUN: %{so} -Wl,-soname,libother.so.1 %t.d/both.o -o %t.d/lib/libnamed.so
// RUN: { %{link} %t.d/own.o %t.d/lib/libboth.so -o %t.d/own.exe 2>&1 || true; } | %FileCheck %s --check-prefix=OWN
// RUN: { %{link} %t.d/own.o -L %t.d/lib -l both -o %t.d/own.exe 2>&1 || true; } | %FileCheck %s --check-prefix=OWN
// RUN: { %{link} %t.d/own.o %t.d/lib/libnamed.so -o %t.d/own.exe 2>&1 || true; } | %FileCheck %s --check-prefix=OWN
// OWN: error [L008E]: [[A:[^ ]*own[.]o]] was built for Kairo ABI 254, but {{[^ ]*}}lib{{both|named}}.so for Kairo ABI 255; rebuild [[A]]
// RUN: test ! -e %t.d/own.exe
// A weak reference loads no library: the program runs without the function. One
// that is loaded gives it the function.
// RUN: %{cxx} -DNUMBER=254 -DPROGRAM=16 -o %t.d/weak.o
// RUN: %{link} %t.d/weak.o --ld-flags=--as-needed %t.d/lib/libnew.so -o %t.d/weak.exe
// RUN: %t.d/weak.exe
// RUN: { %{link} %t.d/weak.o %t.d/lib/libnew.so -o %t.d/weak-new.exe 2>&1 || true; } | %FileCheck %s --check-prefix=WEAK
// RUN: test ! -e %t.d/weak-new.exe
// WEAK: error [L008E]: [[A:[^ ]*weak[.]o]] was built for Kairo ABI 254, but {{[^ ]*}}libnew.so for Kairo ABI 255; rebuild [[A]]
// The library uses the program's copy even when the program itself cannot use
// another's.
// RUN: %{cxx} -DNUMBER=254 -DPROGRAM=4 -fvisibility=protected -o %t.d/own.o
// RUN: { %{link} %t.d/own.o %t.d/lib/libboth.so -o %t.d/own.exe 2>&1 || true; } | %FileCheck %s --check-prefix=OWN
// RUN: test ! -e %t.d/own.exe

// An object with no number: a library that has one is refused, and one that has
// none is of the same age.
// RUN: %{cxx} -DALLOC -DPROGRAM=2 -o %t.d/aged.o
// RUN: { %{link} %t.d/aged.o %t.d/lib/libnew.so -o %t.d/aged.exe 2>&1 || true; } | %FileCheck %s --check-prefix=AGED
// AGED: error [L008E]: [[A:[^ ]*aged[.]o]] was built by a Kairo compiler that records no ABI number, but {{[^ ]*}}libnew.so for Kairo ABI 255; rebuild [[A]]
// RUN: test ! -e %t.d/aged.exe
// RUN: %{link} %t.d/aged.o %t.d/lib/libold.so -o %t.d/aged.exe
// RUN: test -e %t.d/aged.exe

// A library with this compiler's number, one with no Kairo code, and a C++ one
// that runs on Kairo's heap (kcc -heaplib=kairo).
// RUN: %{link} %S/inputs/abi_shared_call.k %t.d/lib/libsame.so -o %t.d/same.exe
// RUN: %t.d/same.exe
// RUN: %{link} %S/inputs/abi_shared_both.k %t.d/lib/libsame.so -o %t.d/same-both.exe
// RUN: %t.d/same-both.exe
// RUN: %{link} %S/inputs/abi_shared_call.k %t.d/lib/libplain.so -o %t.d/plain.exe
// RUN: %t.d/plain.exe
// RUN: %{link} %S/inputs/abi_shared_call.k %t.d/lib/libheap.so -o %t.d/heap.exe
// RUN: %t.d/heap.exe

// A C++ program, which has no Kairo object.
// RUN: %{cxx} -DPROGRAM=6 -o %t.d/cxx.o
// RUN: %{link} %t.d/cxx.o %t.d/lib/libnew.so -o %t.d/cxx.exe
// RUN: test -e %t.d/cxx.exe
