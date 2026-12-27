// A variable of a module, a `pub { }` or `priv { }` group, an `ffi "c" { }` or
// an `eval { }` block is a global, as one at file level is: with no
// initializer and a type that has no default it is refused where it is
// declared. One whose type has a default, or that has a value, is accepted

var top: bool
// CHECK: global_in_block_no_initializer.k:[[@LINE-1]]:{{[0-9]+}}: error [SC179E]: 'top' is declared without an initializer

module outer {
    pub var flag: bool
    // CHECK: global_in_block_no_initializer.k:[[@LINE-1]]:{{[0-9]+}}: error [SC179E]: 'flag' is declared without an initializer
    pub var count: i32
    pub var on: bool = true
    pub var maybe: *i32?

    module inner {
        pub static ready: bool
        // CHECK: global_in_block_no_initializer.k:[[@LINE-1]]:{{[0-9]+}}: error [SC179E]: 'ready' is declared without an initializer
        pub thread at: *i32
        // CHECK: global_in_block_no_initializer.k:[[@LINE-1]]:{{[0-9]+}}: error [SC179E]: 'at' is declared without an initializer
    }
}

pub {
    var seen: bool
    // CHECK: global_in_block_no_initializer.k:[[@LINE-1]]:{{[0-9]+}}: error [SC179E]: 'seen' is declared without an initializer
    var size: usize
}

ffi "c" {
    var shared: *i32
    // CHECK: global_in_block_no_initializer.k:[[@LINE-1]]:{{[0-9]+}}: error [SC179E]: 'shared' is declared without an initializer
    var total: i64
}

eval {
    var known: bool
    // CHECK: global_in_block_no_initializer.k:[[@LINE-1]]:{{[0-9]+}}: error [SC179E]: 'known' is declared without an initializer
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
