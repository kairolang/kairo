// While a function is suspended its caller runs: it may write the place it was
// yielded, the generator's `self` and its `@inout` arguments, and a global.
// A generator keeps a pointer to what it was given, and writes it when resumed.
class Box {
    pub var n: i32? = 41

    fn Box(self) { }

    fn yields_with_self(self) -> yield i32 {
        if self.n? {
            yield 1
            yield self.n + 1
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'self.n' may be null here
// DIAG-NEXT: note {{.*}}: the function is suspended here, and its caller may change 'self.n' before it resumes
        }
    }

    fn yields_in_loop(const self) -> yield i32 {
        if self.n? {
            for var i = 0; i < 2; ++i {
                yield self.n + 1
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'self.n' may be null here
            }
        }
    }

    fn clears(self) -> yield i32 {
        self.n = null
        yield 1
    }
}

fn yields_with_inout(@inout n: i32?) -> yield i32 {
    if n? {
        yield 1
        yield n + 1
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'n' may be null here
    }
}

fn yields_the_place(m: i32?) -> yield i32? {
    var n? = m
    if n? {
        yield n
        yield n + 1
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'n' may be null here
    }
}

fn own_local(m: i32?) -> yield i32 {
    var n? = m
    if n? {
        yield 1
        yield n + 1
    }
}

fn wipes(@inout n: i32?) -> yield i32 {
    n = null
    yield 1
}

fn kept_argument(m: i32?) -> i32 {
    var n? = m
    var it = wipes(&n)
    if n? {
        for x in it { }
        return n + 1
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'n' may be null here
    }

    return 0
}

fn kept_receiver() -> i32 {
    var b = Box()
    var it = b.clears()
    if b.n? {
        for x in it { }
        return b.n + 1
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'b.n' may be null here
    }

    return 0
}

fn iterated_at_once(m: i32?) -> i32 {
    var n? = m
    for x in wipes(&n) { }
    if n? {
        return n + 1
    }

    return 0
}

struct Failed { pub var code: i32 }

fn may_fail() panic -> i32 { panic Failed { code: 1 } }

class Held {
    pub var n: i32? = 41

    fn Held(self) { }

    fn yields_in_try(self) -> yield i32 {
        if self.n? {
            for var i = 0; i < 2; ++i {
                var k = self.n + 1
// DIAG: :[[@LINE-1]]:{{[0-9]+}}: error [SC265E]: 'self.n' may be null here
                try {
                    yield k
                    may_fail()
                    self.n = 3
                } catch { k = 0 }
            }
        }
    }
}

// DIAG-NOT: {{error|warning}}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG
