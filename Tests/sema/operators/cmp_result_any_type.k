// A declared comparison returns whatever its operator declares: `a == b`
// on a proxy type is the proxy, and `a <=> b` is the `<=>`'s own result.
// Neither declaration is an error, and no derived comparison is warned
// about as shadowed by an `op <=>` that derives nothing.

struct Proxy {
    var tag: i32
}

struct P {
    var v: i32
    fn op == (self, o: P) -> Proxy { return Proxy { tag: self.v + o.v } }
    fn op <=> (self, o: P) -> i32 { return self.v - o.v }
    fn op < (self, o: P) -> Proxy { return Proxy { tag: 40 } }
}

fn want_proxy(x: Proxy) -> i32 { return x.tag }

fn main() -> i32 {
    var a = P { v: 1 }
    var b = P { v: 2 }
    var r = a == b
    var s: Proxy = a < b
    var d: i32 = a <=> b
    if want_proxy(r) != 3 { return 1 }
    if want_proxy(a == b) != 3 { return 2 }
    if s.tag != 40 { return 3 }
    if d != -1 { return 4 }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: SC055E
// DIAG-NOT: SC202W
// DIAG-NOT: error [
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
