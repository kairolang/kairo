// An `if`, `while`, `for ... in` or `match` whose head is only a use of an
// unknown macro: the preprocessor reports R013E once and the statement is
// kept, its block parsed in place. Each block here is over 128 tokens long,
// past where a resync after a dropped head stops, so a block cut there would
// leave the rest of the function (or `extend`) parsed one level out, with no
// error of its own or with S047E / S048E / S052E follow-on errors.

struct Counter {
    var n: i32
}

extend Counter {
    eval if backend!(linux) {
        pub static fn make() -> Counter {
            var n: i32 = 0
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            return Counter { n: n }
        }
    } else {
        pub static fn make() -> Counter {
            return Counter { n: 0 }
        }
    }

    pub fn get(const self) -> i32 {
        return self.n
    }
}

fn heads(v: i32) -> i32 {
    var n: i32 = 0
    if nope_if!(v) {
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
    }

    while nope_while!(v) {
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
    }

    for x in nope_for!(v) {
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
        n = n + 1
    }

    match nope_match!(v) {
        case _ {
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
            n = n + 1
        }
    }

    return n
}

fn after(c: Counter) -> i32 {
    return c.get()
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: recovery_unknown_macro_head.k:13:13: error [R013E]: unknown macro 'backend!'
// CHECK: recovery_unknown_macro_head.k:61:8: error [R013E]: unknown macro 'nope_if!'
// CHECK: recovery_unknown_macro_head.k:94:11: error [R013E]: unknown macro 'nope_while!'
// CHECK: recovery_unknown_macro_head.k:127:14: error [R013E]: unknown macro 'nope_for!'
// CHECK: recovery_unknown_macro_head.k:160:11: error [R013E]: unknown macro 'nope_match!'
