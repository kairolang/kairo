// A C++ function that takes its argument by a reference it may write ends the
// checks on it, as an `@inout` parameter does; by value or `const T&` it does
// not.
ffi "c++" import "inputs/weaken_reference.hh"
ffi "c++" import "utility"

class Box {
    pub var n: i32? = 41

    fn Box(self) { }
}

fn forwarded(m: i32?) -> i32 {
    var n? = m
    if n? {
        reset(n)
        return n + 1
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'n' may be null here
// DIAG-NEXT: note {{.*}}: this call may write what it is given here, so it may change 'n'
    }

    return 0
}

fn forwarded_field() -> i32 {
    var b = Box()
    if b.n? {
        reset(b.n)
        return b.n + 1
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'b.n' may be null here
    }

    return 0
}

fn forwarded_owner() -> i32 {
    var b = Box()
    if b.n? {
        reset_n(b)
        return b.n + 1
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'b.n' may be null here
    }

    return 0
}

fn in_loop() -> i32 {
    var b = Box()
    var r = 0
    if b.n? {
        for var i = 0; i < 2; ++i {
            r += b.n
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'b.n' may be null here
            reset_n(b)
        }
    }

    return r
}

fn only_read(m: i32?) -> i32 {
    var n? = m
    var b = Box()
    if n? && b.n? {
        read(n)
        read_value(n)
        read(b)
        return n + b.n
    }

    return 0
}

// DIAG-NOT: {{error|warning}}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG
