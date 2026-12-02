// Run: a check inside a `finally` body narrows the captured nullable for the
// rest of that check, as in any block: `->` through a `*T?`, passing it
// where a `*T` is expected, `@destroy`, and a value nullable local. The
// body runs at scope exit, so it sees the variable's value then.

import std::io::println

static dtors: i32 = 0

class CI {
    pub var n: i32 = 0
    fn bump(self) { self.n += 1 }
    fn op finally(self) { dtors += 1 }
}

fn take(c: *CI) { println(f"take {c->n}") }

fn arrow(ci: *CI?) {
    finally { if ci != &null { ci->bump() } }
}

fn call(ci: *CI?) {
    finally { if ci != &null { take(ci) } }
}

fn destroy(ci: *CI?) {
    finally { if ci != &null { @destroy ci } }
}

fn late(c: *CI) {
    var p: *CI? = &null
    finally { if p? { take(p) } else { println("late null") } }
    p = c
}

fn local_value(k: i32?) {
    var v: i32? = k
    finally { if v? { println(f"local {v + 1}") } else { println("local null") } }
}

fn main() -> i32 {
    var c = CI()
    arrow(&c)
    arrow(&null)
    println(f"after arrow {c.n}")
    call(&c)
    call(&null)
    var *h = @create CI()
    destroy(h)
    destroy(&null)
    println(f"dtors {dtors}")
    late(&c)
    local_value(41)
    local_value(null)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error

// RUN: { %kairo %s --print-ir 2>&1 || true; } | %FileCheck %s --check-prefix=CXX
// CXX: __value()

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines < %t.out
// OUT:      after arrow 1
// OUT-NEXT: take 1
// OUT-NEXT: dtors 1
// OUT-NEXT: take 1
// OUT-NEXT: local 42
// OUT-NEXT: local null
