// kcc reports P012W as kairo does: in the default Linux build the host's
// system directories come after every sysroot root, and a header found there
// while an -I root that claims its first directory lacks it (or an -I root
// that does not exist) used the host's copy in place of the root's. C and C++
// inputs alike; a warning, so the object is still written. A header the host
// alone provides, or one the -I root holds, stays silent.
// NIX_CFLAGS_COMPILE's -isystem dir plays the host's /usr/include.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-glibc
// RUN: rm -rf %t && mkdir -p %t/host/vlib %t/root/vlib %t/full/vlib %t/other
// RUN: printf '#pragma once\nstatic inline int vlib_v(void) { return 7; }\n' > %t/host/vlib/v.h
// RUN: printf '#pragma once\nstatic inline int vlib_v(void) { return 1; }\n' > %t/full/vlib/v.h
// RUN: printf '#include <vlib/v.h>\nint use(void) { return vlib_v(); }\n' > %t/use.cc
// RUN: cp %t/use.cc %t/use.c

// RUN: env 'NIX_CFLAGS_COMPILE=-isystem %t/host' %kcc -fsyntax-only %t/use.cc -I %t/root 2>&1 | %FileCheck %s --check-prefix=HOLD -DT=%t --implicit-check-not=P012W
// RUN: env 'NIX_CFLAGS_COMPILE=-isystem %t/host' %kcc -fsyntax-only %t/use.c -I %t/root 2>&1 | %FileCheck %s --check-prefix=HOLD -DT=%t --implicit-check-not=P012W
// HOLD: use.{{cc|c}}:1:10: warning [P012W]: 'vlib/v.h' was found only in the host's system directory '[[T]]/host', not in an include root
// HOLD-NEXT: note [I900N]: the include root '[[T]]/root' has 'vlib' but not 'vlib/v.h'
// HOLD-NEXT: note [P012N]: searched the include roots [[T]]/root and the sysroot

// RUN: env 'NIX_CFLAGS_COMPILE=-isystem %t/host' %kcc -fsyntax-only %t/use.cc -I %t/missing 2>&1 | %FileCheck %s --check-prefix=MISS -DT=%t --implicit-check-not=P012W
// MISS: use.cc:1:10: warning [P012W]: 'vlib/v.h' was found only in the host's system directory
// MISS-NEXT: note [I900N]: the include root '[[T]]/missing' does not exist

// RUN: rm -f %t/use.o
// RUN: env 'NIX_CFLAGS_COMPILE=-isystem %t/host' %kcc -c %t/use.cc -o %t/use.o -I %t/root 2>&1 | %FileCheck %s --check-prefix=OBJ
// OBJ: warning [P012W]
// RUN: test -f %t/use.o

// RUN: env 'NIX_CFLAGS_COMPILE=-isystem %t/host' %kcc -fsyntax-only %t/use.cc 2>&1 | %FileCheck %s --check-prefix=QUIET --allow-empty
// RUN: env 'NIX_CFLAGS_COMPILE=-isystem %t/host' %kcc -fsyntax-only %t/use.cc -I %t/other 2>&1 | %FileCheck %s --check-prefix=QUIET --allow-empty
// RUN: env 'NIX_CFLAGS_COMPILE=-isystem %t/host' %kcc -fsyntax-only %t/use.cc -I %t/full -I %t/root 2>&1 | %FileCheck %s --check-prefix=QUIET --allow-empty
// QUIET-NOT: P012W
// QUIET-NOT: error
