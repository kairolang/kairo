// An address of a local kept past the local's block dangles even when the
// local is read or written before then, as long as that is a plain use of a
// number: no code runs that could take the address back.

static g: *i32? = &null

struct Pair {
    var n: i32
    var m: i32
}

fn written() {
    var a = 1
    g = &a
    a += 1
}

fn read() -> i32 {
    var b = 1
    g = &b
    var r = b + 1
    return r
}

fn field_written() {
    var c = Pair { n: 1, m: 2 }
    g   = &c.n
    c.m = 3
}

fn held_by_local() -> *i32 {
    var d  = 1
    var *p = &d
    d += 1
    return p
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: address_stored_then_number_used.k:14:9: error [SC484E]: a pointer that borrows 'a' is stored to the static variable 'g', but 'a' is destroyed at the end of its block
// CHECK: address_stored_then_number_used.k:20:9: error [SC484E]: a pointer that borrows 'b' is stored to the static variable 'g', but 'b' is destroyed at the end of its block
// CHECK: address_stored_then_number_used.k:27:11: error [SC484E]: a pointer that borrows 'c' is stored to the static variable 'g', but 'c' is destroyed at the end of its block
// CHECK: address_stored_then_number_used.k:35:12: error [SC484E]: a pointer that borrows 'd' is returned from the function, but 'd' is destroyed at the end of its block
