// In a generic body a call may wait for an instance to pick its callee: an
// argument stays checked across it only when every candidate only reads it.

class <T> Gen {
    pub var n: i32? = 41
    pub var t: T

    fn Gen(self, t: T) { self.t = t }

    fn clear(self, x: T) { self.n = null }
    fn look(const self, x: T) { }
}

fn <T impl Copyable> writes(t: T) -> i32 {
    var b = Gen<T>(t)
    if b.n? {
        Gen<T>::clear(b, t)
        return b.n + 1
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'b.n' may be null here
    }

    return 0
}

fn <T impl Copyable> reads(t: T) -> i32 {
    var b = Gen<T>(t)
    if b.n? {
        Gen<T>::look(b, t)
        return b.n + 1
    }

    return 0
}

fn <T impl Copyable> loop_writes(t: T) -> i32 {
    var b = Gen<T>(t)
    var r = 0
    if b.n? {
        for var i = 0; i < 2; ++i {
            r += b.n
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'b.n' may be null here
            Gen<T>::clear(b, t)
        }
    }

    return r
}

fn instances() -> i32 { return writes(1) + reads(2) + loop_writes(3) }

// DIAG-NOT: {{error|warning}}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG
