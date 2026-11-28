// A sysroot without system headers fails every C++ header set the library
// imports, and each "file not found" is rendered from the pool worker that
// parses that set. With two workers, both must not wait on line indexes
// queued behind themselves: the compile ends at once instead of stalling
// for about a minute here, and far longer where sleeps round up to a
// coarse timer tick (Windows).

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell
// RUN: rm -rf %t.root && mkdir -p %t.root
// RUN: { timeout 30 %kairo %s --type-check-only --threads=2 --sysroot=%t.root 2>&1; echo "exit=$?"; } | %FileCheck %s
// CHECK: error [CL001E]: '{{.+}}' file not found
// CHECK: exit=1
