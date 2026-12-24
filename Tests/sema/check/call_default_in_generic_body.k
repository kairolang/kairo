// In a generic body a call writes every generic argument out to take a
// default. Beside a pack parameter, or on an element of a pack, it cannot, and
// the error says so. The arguments written by hand are accepted, and so is the
// default of a callee with no pack.

fn <T, U = i16, ...R> head(x: *T, ...rest: R) -> usize = sizeof(U)
fn <T, U = i32> width(x: T) -> usize = sizeof(U)

fn <T> beside(x: *T) -> usize = head(x, 1 as i64)
fn <T> written(x: *T) -> usize = head<T, i16>(x, 1 as i64)
fn <T> plain(x: *T) -> usize = width(x)

fn <...R> each(...rs: R) -> usize {
    var n: usize = 0
    for r in rs {
        n += width(r)
    }

    return n
}

fn main() -> i32 {
    var b: u8 = 1
    return (head(&b, b) + written(&b) + plain(&b)) as i32 - 8
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: call_default_in_generic_body.k:9:{{[0-9]+}}: error [SC063E]: no matching overload for call to 'head'
// CHECK-NEXT: in a generic body 'U' takes no default beside the parameter pack 'R'; write the arguments ahead of the pack, 'head<...>'
// CHECK: call_default_in_generic_body.k:16:{{[0-9]+}}: error [SC063E]: no matching overload for call to 'width'
// CHECK-NEXT: 'U' takes no default where an argument is an element of a parameter pack
