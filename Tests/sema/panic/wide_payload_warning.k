// A panic payload over 8 bytes is warned where its panic set is formed:
// one such error type makes every function whose set holds it return its
// result through memory. A payload of 8 bytes or less is quiet, and so is
// a wide result type beside small payloads (only the remark says that).

struct Small { var code: i64 }
struct Wide { var a: i64; var b: i64 }
enum Fault { Io { fd: i64, at: i64 }, Gone }
struct Big { var a: i64; var b: i64; var c: i64 }

fn small(n: i32) panic(Small) -> i32 {
    if n < 0 {
        panic Small { code: 1 }
    }

    return n
}

fn wide(n: i32) panic(Wide) -> i32 {
    if n < 0 {
        panic Wide { a: 1, b: 2 }
    }

    return n
}

fn fault(n: i32) panic(Fault) -> i32 {
    if n < 0 {
        panic Fault::Gone
    }

    return n
}

fn big_ok(n: i32) panic(Small) -> Big {
    if n < 0 {
        panic Small { code: 2 }
    }

    return Big { a: 1, b: 2, c: 3 }
}

fn main() -> i32 {
    return (try small(3) catch => 0) + (try wide(4) catch => 0) + (try fault(5) catch => 0) + ((try big_ok(6) catch => Big { a: 0, b: 0, c: 0 }).a as i32)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="warning ["
// CHECK-DAG: wide_payload_warning.k:19:4: warning [SC001W]: panic payload 'Wide' is 16 bytes; one over 8 bytes makes every function whose panic set holds it return through memory
// CHECK-DAG: wide_payload_warning.k:7:1: note [I900N]: 'Wide' is declared here; keep its bulky part behind a pointer to make it 8 bytes or less
// CHECK-DAG: wide_payload_warning.k:27:4: warning [SC001W]: panic payload 'Fault' is 24 bytes
// CHECK-DAG: wide_payload_warning.k:8:1: note [I900N]: 'Fault' is declared here
