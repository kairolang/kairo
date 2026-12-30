// A C++ file includes a module of Kairo's library by its path in the library,
// quoted or angled, as clang finds it: no -I and no .k on the command line. The
// module is part of the build once, whoever includes it, and a file of the
// project with the same path comes first

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d && cd %S/inputs/library_include

// Two C++ files, through a header they share
// RUN: %kcc main.cpp second.cpp -o %t.d/app > %t.d/app.txt 2>&1
// RUN: test ! -s %t.d/app.txt
// RUN: %t.d/app | %FileCheck %s
// CHECK: from the header
// CHECK-NEXT: from second
// CHECK-NEXT: from main

// The header alone, and the file a dependency file names
// RUN: %kcc -fsyntax-only say.hh > %t.d/alone.txt 2>&1
// RUN: test ! -s %t.d/alone.txt
// RUN: %kcc -c -MD -MF %t.d/second.d second.cpp -o %t.d/second.o
// RUN: %FileCheck %s --check-prefix=DEP < %t.d/second.d
// DEP: std/io.k

// The project's own std/io.k is the one beside the includer
// RUN: %kcc -c -MD -MF %t.d/own.d own/use.cpp -o %t.d/own.o
// RUN: %FileCheck %s --check-prefix=OWN < %t.d/own.d
// OWN: own/std/io.k
