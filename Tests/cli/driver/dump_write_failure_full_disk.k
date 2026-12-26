// A dump whose file opens and then takes no bytes (a full disk) is the error
// that names the dump, and the compiler goes on: a stream closed with its
// error unread ends the process.
// REQUIRES: system-linux

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --dump-interface=/dev/full --dump-deps=/dev/full 2>&1 || true; } | %FileCheck %s
// RUN: { %kairo %s --type-check-only --emit-ast-bin=/dev/full 2>&1 || true; } | %FileCheck %s --check-prefix=AST
// CHECK-NOT: LLVM ERROR
// CHECK: error [U023E]: cannot write interface dump '/dev/full'
// CHECK: error [U023E]: cannot write dependency dump '/dev/full'
// AST-NOT: LLVM ERROR
// AST: [U023F]: cannot write /dev/full
