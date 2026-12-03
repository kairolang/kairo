// A const function reads only its inputs. A fixed array is never passed by
// value: `const xs: [T; N]` is the caller's array, so naming it is a read of
// memory the caller may change between two calls, as for a const record. A
// record's static field is static storage like any global: a const function
// may not read it and a @pure function may not write it. A by-value record
// is a copy, an array field in it included; an eval field is a value.

struct Wrap {
    var a: [i32; 3]
}

class Cnt {
    static n: i32 = 0
    eval K: i32 = 3
    var v: i32 = 1
}

fn arr_index(const xs: [i32; 3]) const -> i32 { return xs[0] }
fn arr_nested(const xs: [[i32; 2]; 2]) const -> i32 { return xs[1][0] }
fn arr_loop(const xs: [i32; 3]) const -> i32 {
    var t: i32 = 0
    for x in xs {
        t += x
    }

    return t
}
fn static_read(x: i32) const -> i32 { return Cnt::n + x }
@pure fn static_write(x: i32) -> i32 {
    Cnt::n = x
    return x
}

fn by_value(w: Wrap) const -> i32 { return w.a[0] + w.a[2] }
fn eval_field(x: i32) const -> i32 { return Cnt::K + x }
fn arr_unread(const xs: [i32; 3], x: i32) const -> i32 { return x }
@pure fn arr_pure(const xs: [i32; 3]) -> i32 { return xs[0] }
@pure fn static_pure(x: i32) -> i32 { return Cnt::n + x }

fn main() -> i32 { return 0 }

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
// CHECK: const_fn_reads_array_static.k:18:{{[0-9]+}}: error [SC200E]: 'arr_index' is const, so it cannot read 'xs', which is passed by reference
// CHECK: const_fn_reads_array_static.k:19:{{[0-9]+}}: error [SC200E]: 'arr_nested' is const, so it cannot read 'xs', which is passed by reference
// CHECK: const_fn_reads_array_static.k:22:{{[0-9]+}}: error [SC200E]: 'arr_loop' is const, so it cannot read 'xs', which is passed by reference
// CHECK: const_fn_reads_array_static.k:28:{{[0-9]+}}: error [SC200E]: 'static_read' is const, so it cannot read the static field 'n'
// CHECK: const_fn_reads_array_static.k:30:{{[0-9]+}}: error [SC200E]: 'static_write' is @pure, so it cannot write the static field 'n'
