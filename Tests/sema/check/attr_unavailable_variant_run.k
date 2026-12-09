// An enum with an `@unavailable` variant and a struct with an
// `@unavailable` field build and run when nothing names either: the marked
// declarations stay in the layout, and the others work as usual.
// attr_unavailable_variant.k: each use is SC396E.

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
        } case Family::Inet6 {
            return 30
        } default {
            return 100
        }
    }
}

fn main() -> i32 {
    var s    = Sock()
    var diff = if (Family::Inet6 != Family::Inet) => (8) else => 0
    // 1 + 30 + 3 + 8 = 42
    return pick(Family::Inet) + pick(Family::Inet6) + s.fd + diff
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 42
