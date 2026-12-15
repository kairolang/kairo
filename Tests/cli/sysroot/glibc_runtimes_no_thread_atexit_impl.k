// glibc releases below 2.18 have no __cxa_thread_atexit_impl. The runtimes are built once,
// against the glibc floor, and serve every release, so libc++abi must not be configured to
// call it (a thread_local with a destructor then fails to link on glibc 2.17). musl's recipe
// says the same since musl has none.
//
// Not covered here: linking a thread_local with a destructor against glibc2.17, which needs
// a regenerated runtimes template.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell
// RUN: python3 %S/inputs/glibc_thread_atexit_def.py %S/../../../Scripts | %FileCheck %s
// CHECK: musl impl off
// CHECK: glibc impl off
// CHECK: floor 2.17
