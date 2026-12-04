// A const function reads only its inputs, so it writes no memory outside its
// locals either. An assignment or a step of a global, a record's static field
// or a place behind a pointer is reported as the write it is, once: its target
// is not also reported as a read. A read beside the write (an index into a
// local array) is still a read. Writing a local is allowed.

var g: i32 = 0

class Cnt {
    static n: i32 = 0
    var v: i32 = 1
}

fn global_write(x: i32) const -> i32 {
    g = x
    return x
}
fn global_read(x: i32) const -> i32 { return g + x }
fn global_step(x: i32) const -> i32 {
    ++g
    return x
}
fn global_compound(x: i32) const -> i32 {
    g += x
    return x
}
fn static_write(x: i32) const -> i32 {
    Cnt::n = x
    return x
}
fn static_read(x: i32) const -> i32 { return Cnt::n + x }
fn arrow_write(p: *Cnt, x: i32) const -> i32 {
    p->v = x
    return x
}
fn deref_write(p: *i32, x: i32) const -> i32 {
    *p = x
    return x
}
fn index_reads_global(x: i32) const -> i32 {
    var a: [i32; 2] = [0, 0]
    a[g] = x
    return a[0]
}
fn local_write(x: i32) const -> i32 {
    var c = Cnt()
    c.v = x
    var a: [i32; 2] = [0, 0]
    a[0] = x
    var i: i32 = 0
    ++i
    return c.v + a[0] + i
}
@pure fn pure_reads_global(x: i32) -> i32 { return g + Cnt::n + x }

fn main() -> i32 { return 0 }

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
// CHECK: const_fn_writes_global.k:15:5: error [SC200E]: 'global_write' is const, so it cannot write the global 'g'
// CHECK: const_fn_writes_global.k:18:{{[0-9]+}}: error [SC200E]: 'global_read' is const, so it cannot read the global 'g'
// CHECK: const_fn_writes_global.k:20:5: error [SC200E]: 'global_step' is const, so it cannot write the global 'g'
// CHECK: const_fn_writes_global.k:24:5: error [SC200E]: 'global_compound' is const, so it cannot write the global 'g'
// CHECK: const_fn_writes_global.k:28:5: error [SC200E]: 'static_write' is const, so it cannot write the static field 'n'
// CHECK: const_fn_writes_global.k:31:{{[0-9]+}}: error [SC200E]: 'static_read' is const, so it cannot read the static field 'n'
// CHECK: const_fn_writes_global.k:33:5: error [SC200E]: 'arrow_write' is const, so it cannot assign through a pointer
// CHECK: const_fn_writes_global.k:37:5: error [SC200E]: 'deref_write' is const, so it cannot assign through a pointer
// CHECK: const_fn_writes_global.k:42:7: error [SC200E]: 'index_reads_global' is const, so it cannot read the global 'g'
