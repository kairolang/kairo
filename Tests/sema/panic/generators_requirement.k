// A `panic` generator may be an interface requirement. A conformer's
// generator returns the requirement's handle, as an override returns its
// base's: a call of the conformer, and a call through the bound, make
// `PanicYield<T, req set>`, whatever the conformer's own (smaller) set, and
// the steps of that handle may panic with the requirement's set. A
// conformer's set is held to the requirement's (SC208E). A generator with no
// declared set has no handle to meet it with.

struct E1 { var code: i32 }
struct E2 { }
struct E3 { }

interface Src {
    fn items(self, n: i32) panic(E1, E2) -> yield i32
}

class Full impl Src {
    fn items(self, n: i32) panic(E1, E2) -> yield i32 {
        yield n
    }
}

class Small impl Src {
    fn items(self, n: i32) panic(E1) -> yield i32 {
        yield n
    }
}

class Quiet impl Src {
    fn items(self, n: i32) -> yield i32 {
        yield n
    }
}

// --- accepted -------------------------------------------------------------

fn <T impl Src> via_bound(x: T) -> i32 {
    try {
        for v in x.items(1) {
            return v
        }
    } catch e: E1 {
        return e.code
    } catch e: E2 {
        return 0
    }

    return 0
}

fn <T impl Src> held(x: T) panic(E1, E2) -> i32 {
    var g  = x.items(1)
    var v? = g.next()
    return 0
}

fn direct(f: Full, s: Small, q: Quiet) panic(E1, E2) -> i32 {
    var a = f.items(1)
    var b: typeof(a) = s.items(2)
    var c: typeof(a) = q.items(3)
    for v in s.items(3) {
        return v
    }

    return 0
}

fn callers(f: Full, s: Small, q: Quiet) -> i32 {
    return via_bound<Full>(f) + via_bound(s) + via_bound(q)
}

// --- rejected -------------------------------------------------------------

class Wide impl Src {
    fn items(self, n: i32) panic(E3) -> yield i32 {
        yield n
    }
}

// Met structurally, a generator with no declared set has no handle to widen.
class Plain {
    fn Plain(self) { }
    pub fn items(self, n: i32) -> yield i32 {
        yield n
    }
}

fn plain_use() -> i32 {
    return via_bound(Plain())
}

fn own_handle(s: Small) panic(E1) -> i32 {
    var g: PanicYield<i32, E1> = s.items(1)
    return 0
}

fn uncaught(s: Small) -> i32 {
    for v in s.items(1) {
        return v
    }

    return 0
}

fn <T impl Src> unbound(x: T) -> i32 {
    for v in x.items(1) {
        return v
    }

    return 0
}


// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK: generators_requirement.k:75:{{[0-9]+}}: error [SC208E]: 'E3' is not in the panic set of 'Src::items', which this implements; a conforming method's set must be a subset of it
// CHECK: generators_requirement.k:14:5: note [SC208N]: 'Src::items' is declared here
// CHECK: generators_requirement.k:89:{{[0-9]+}}: error [SC116E]: a generator with no declared panic set that meets the panicking generator requirement 'Src::items' is not yet supported
// CHECK: generators_requirement.k:93:{{[0-9]+}}: error [SC028E]: cannot convert 'PanicYield<i32, {{E[12]}}, {{E[12]}}>' to 'PanicYield<i32, E1>'
// CHECK: generators_requirement.k:98:{{[0-9]+}}: error [SC221E]: unhandled panic: 'items' may panic with '{{E[12]}}' and '{{E[12]}}', and 'uncaught' is not marked 'panic'
// CHECK: generators_requirement.k:98:{{[0-9]+}}: note [SC221N]: or put the loop in a 'try' and handle it there
// CHECK: generators_requirement.k:106:{{[0-9]+}}: error [SC221E]: unhandled panic: 'items' may panic with '{{E[12]}}' and '{{E[12]}}', and 'unbound' is not marked 'panic'
