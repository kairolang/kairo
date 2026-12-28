// A warning clang gives only under a flag is about the project's files: none is
// reported in a header of the library. Such a file is told by where it lies,
// beside the builtin tree of this compile: the project's own lib/rt/ keeps its
// warnings. A library macro warns where the project uses it. What clang shows by
// default stays: the library runs the deprecated destructor of the project's
// class. An error in a library header is reported

ffi "c++" import "./inputs/library_headers/lib/rt/alloc.h"

fn main() -> i32 {
    var some: [Held]
    return own(some.size() as i32, 0)
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot
// RUN: rm -rf %t.lib %t.d && %overlay_builtins %t.lib
// RUN: cp -RL %t.lib/rt %t.lib/copy && rm -rf %t.lib/rt && mv %t.lib/copy %t.lib/rt
// RUN: cat %S/inputs/library_headers/more.h >> %t.lib/rt/alloc.h

// RUN: %kairo_overlay --builtins-dir=%t.lib/builtin --cxx-include %t.lib %s --Wall --Wextra -c -o %t.o --cache-dir %t.d 2>&1 | %FileCheck %s --implicit-check-not=warning
// RUN: not %kairo_overlay --builtins-dir=%t.lib/builtin --cxx-include %t.lib %s --error=C1114 --Wall -c -o %t.o --cache-dir %t.d 2>&1 | %FileCheck %s --check-prefix=DENIED --implicit-check-not=C1114
// CHECK-DAG: library_headers/lib/rt/alloc.h:4:{{[0-9]+}}: warning [C1114W]: unused parameter 'not_read'
// CHECK-DAG: library_headers/lib/rt/alloc.h:5:{{[0-9]+}}: warning [C1120W]: unused variable 'spare'
// CHECK-DAG: library_headers/lib/rt/alloc.h:6:{{[0-9]+}}: warning [C1120W]: unused variable 'from_macro'
// CHECK-DAG: warning [C262W]: '~Held' is deprecated: use Fresh
// DENIED: library_headers/lib/rt/alloc.h:4:{{[0-9]+}}: error [C1114E]: unused parameter 'not_read'

// RUN: not %kairo_overlay --builtins-dir=%t.lib/builtin --cxx-include %t.lib %s --cxx-define KAIRO_TEST_BROKEN -c -o %t.o --cache-dir %t.d 2>&1 | %FileCheck %s --check-prefix=BROKEN
// BROKEN: error {{.*}}use of undeclared identifier 'no_such_name'
