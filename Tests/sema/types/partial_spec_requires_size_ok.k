// `requires sizeof T` is decided, with no error, for a plain record, a
// zero-sized generic instance and void: the instance is named at every
// position a type can be (a field, a parameter, a return type, a pointer, an
// array element, and an expression head).

struct Guard { }
struct Wide { var a: u64; var b: u64 }
struct <T> Box { var v: T }

struct <T> Fit { var v: T }
struct <P> Fit<P> requires sizeof P <= 8 { var small: P }

struct <T> Pick { var tag: u8 }
struct <T> Pick<T> requires sizeof T == 0 { var tag: u8; var extra: u8 }

struct Holder {
    var a: Fit<Wide>
    var b: Fit<u32>
    var c: Pick<Box<Guard>>
    var d: *Pick<void>
    var e: [Pick<Guard>; 2]
}

fn take(f: Fit<Wide>, p: *Pick<Guard>) -> Pick<Box<Guard>> {
    return Pick<Box<Guard>> { tag: 1, extra: 2 }
}

fn main() -> i32 {
    var w = Fit<Wide> { v: Wide { a: 1, b: 2 } }
    var s = Fit<u8> { small: 3 }
    var g = Pick<Guard> { tag: 1, extra: 2 }
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --allow-empty --implicit-check-not=error
