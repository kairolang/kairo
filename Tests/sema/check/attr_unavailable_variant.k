// `@unavailable("reason")` on an enum variant and on a field: every use is
// SC396E naming the reason, in a constructor, a match pattern and a
// comparison, a field read and a field write. The other variants and fields
// are unaffected, and a program that names none of the marked ones builds
// and runs (attr_unavailable_variant_run below).

enum Family {
    Inet
    @unavailable("no unix sockets on this tier")
    Unix
    Inet6
}

struct Sock {
    var fd: i32 = 3
    @unavailable("no peer credentials on this tier")
    var cred: i32 = 0
}

fn pick(f: Family) -> i32 {
    match f {
        case Family::Inet {
            return 1
        } case Family::Unix {
            return 2
        } default {
            return 3
        }
    }
}

fn main() -> i32 {
    var a = Family::Inet
    var b = Family::Unix
    if a == Family::Unix {
        return 9
    }

    var s = Sock()
    s.cred = 4
    return pick(a) + pick(Family::Inet6) + s.fd + s.cred
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK-DAG: attr_unavailable_variant.k:24:{{[0-9]+}}: error [SC396E]: 'Unix' is unavailable: no unix sockets on this tier
// CHECK-DAG: attr_unavailable_variant.k:34:{{[0-9]+}}: error [SC396E]: 'Unix' is unavailable: no unix sockets on this tier
// CHECK-DAG: attr_unavailable_variant.k:35:{{[0-9]+}}: error [SC396E]: 'Unix' is unavailable: no unix sockets on this tier
// CHECK-DAG: attr_unavailable_variant.k:40:{{[0-9]+}}: error [SC396E]: 'cred' is unavailable: no peer credentials on this tier
// CHECK-DAG: attr_unavailable_variant.k:41:{{[0-9]+}}: error [SC396E]: 'cred' is unavailable: no peer credentials on this tier
