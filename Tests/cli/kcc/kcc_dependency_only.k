// -M and -MM preprocess and print the make rule, as with clang: no object, no
// link. -MM leaves system headers out; -o names the file the rule goes to.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d && cd %t.d
// RUN: echo '#define V 0' > %t.d/dep.h
// RUN: printf '#include <stddef.h>\n#include "dep.h"\nint main(void) { return V; }\n' > %t.d/a.c

// RUN: %kcc -MM %t.d/a.c 2>&1 | %FileCheck %s --check-prefix=USER
// USER-NOT: {{warning|error|stddef}}
// USER: a.o:
// USER: dep.h
// USER-NOT: stddef
// RUN: %kcc -M %t.d/a.c 2>&1 | %FileCheck %s --check-prefix=ALL
// ALL: a.o:
// ALL: stddef.h

// RUN: %kcc -MM %t.d/a.c -o %t.d/a.d
// RUN: %FileCheck %s --check-prefix=USER < %t.d/a.d
// RUN: %kcc -MM -c %t.d/a.c -o %t.d/c.d
// RUN: %FileCheck %s --check-prefix=USER < %t.d/c.d
// RUN: not ls %t.d/a.o %t.d/a.out
