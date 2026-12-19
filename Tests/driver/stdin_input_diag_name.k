// A diagnostic in a module read from standard input names the file <stdin>,
// as clang does for `-x c -`, never the temporary file the source is staged in.

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// REQUIRES: shell
// RUN: { printf 'fn main() -> i32 {\n    return missing_name\n}\n' | %kairo -x kairo - --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: <stdin>:2:
// CHECK-SAME: error
// CHECK-NOT: stdin.k
