// Every token of a macro expansion has the invocation's range, so "inside
// this declaration" is read off the tree: a use of a marked function from a
// sibling the same invocation made is reported, and a use from inside the
// marked declaration itself is not. An `@unavailable` declaration silences
// only what it holds, never the sibling walked after it.

macro old!(n) {
    @deprecated("old")
    fn old_one(k: i32) -> i32 {
        return if (k == 0) => (n) else => old_one(k - 1)
    }

    fn use_old() -> i32 {
        return old_one(1)
    }
}

macro gone!(n) {
    @unavailable("gone")
    fn gone_one() -> i32 {
        return n
    }

    @unavailable("also gone")
    fn gone_two() -> i32 {
        return gone_one()
    }

    fn use_gone() -> i32 {
        return gone_one()
    }
}

// The recursive use alone: nothing to report.
macro alone!(n) {
    @deprecated("alone")
    fn lone_one(k: i32) -> i32 {
        return if (k == 0) => (n) else => lone_one(k - 1)
    }
}

old!(3)
gone!(3)
alone!(3)

fn main() -> i32 {
    return use_old() - 3
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not=SC146W --implicit-check-not=SC396E
// CHECK-DAG: attributes_in_macro.k:[[@LINE-10]]:1: warning [SC146W]: 'old_one' is deprecated: old
// CHECK-DAG: attributes_in_macro.k:[[@LINE-10]]:1: error [SC396E]: 'gone_one' is unavailable: gone
