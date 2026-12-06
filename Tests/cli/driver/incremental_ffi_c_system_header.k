// The object key of a TU names how each header it can reach was imported
// (`ffi "c"` wraps it in extern "C") only for a user header. A system
// header declares its own C linkage, so switching its import between "c"
// and "c++" reuses every object, the importing module's and those of the
// builtin modules that reach the same header. Switching a user header's
// import recompiles the importer and every module that reaches it.

// --- lit wiring -----------------------------------------------------------
// Compiled from %t.d, as the incremental_*.k tests are (incremental_noop.k
// says why).
// REQUIRES: default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d && cp -r %S/inputs/incremental_ffi_c %t.d/s
// RUN: rm -f %t.d/a1 %t.d/a2 %t.d/a3
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kairo -I %t.d/s %t.d/s/main.k -o %t.d/a1 --cache-dir %t.d/c
// RUN: sed -e 's/ffi "c" import "stdlib.h"/ffi "c++" import "stdlib.h"/' %t.d/s/wrap.k > %t.d/w && mv %t.d/w %t.d/s/wrap.k
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kairo -I %t.d/s %t.d/s/main.k -o %t.d/a2 --cache-dir %t.d/c --print-stats -v 2>&1 | %FileCheck %s --check-prefix=SYS
// SYS-NOT: incremental: compiling
// SYS: [stats] incremental: {{[1-9][0-9]*}} reused, 0 compiled, 0 stored
// RUN: %t.d/a2
// RUN: sed -e 's/ffi "c" import "mine.h"/ffi "c++" import "mine.h"/' %t.d/s/wrap.k > %t.d/w && mv %t.d/w %t.d/s/wrap.k
// RUN: cd %t.d && env KAIRO_NO_CACHE=0 %kairo -I %t.d/s %t.d/s/main.k -o %t.d/a3 --cache-dir %t.d/c --print-stats -v 2>&1 | %FileCheck %s --check-prefix=USER
// USER-DAG: incremental: compiling wrap (changed: headers)
// USER-DAG: incremental: compiling main (changed: headers)
// USER: [stats] incremental: {{[1-9][0-9]*}} reused, 2 compiled, 2 stored
// RUN: %t.d/a3
