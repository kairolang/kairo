// A nullable pointer becomes raw only with its own pointee or as
// `unsafe *void` (casting.mdx, Raw pointer cast). Any other pointee is
// SC091E, with a note and a fix-it chaining a second cast through the
// pointer's own raw type. The way back keeps the pointee too (SC091E),
// and both directions need `unsafe` (SC023E).

class Node { pub var v: i32 = 0 }

fn main() -> i32 {
    var x: i32 = 1
    var n = Node()
    var q: *i32? = null
    var m: *Node? = null
    var f = unsafe (q as unsafe *f32)
    var g = unsafe (m as unsafe *i32)
    var h = q as unsafe *i32
    var vr = unsafe (&x as unsafe *void)
    var s = unsafe (vr as *i32?)
    var ok = unsafe ((q as unsafe *i32) as unsafe *f32)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only -A SC226W 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error [" --implicit-check-not="warning ["
// DIAG: {{.*}}:14:21: error [SC091E]: cannot cast '*i32?' to 'unsafe *f32': a nullable pointer becomes raw only with its own pointee or as 'unsafe *void'
// DIAG-NEXT: fix-it:"{{.*}}":{14:21-14:21}:"("
// DIAG-NEXT: fix-it:"{{.*}}":{14:22-14:22}:" as unsafe *i32)"
// DIAG-NEXT: {{.*}}:14:21: note [I900N]: cast it to 'unsafe *i32' first, then reinterpret that raw pointer as 'unsafe *f32'
// DIAG: {{.*}}:15:21: error [SC091E]: cannot cast '*Node?' to 'unsafe *i32': a nullable pointer becomes raw only with its own pointee or as 'unsafe *void'
// DIAG-NEXT: fix-it:"{{.*}}":{15:21-15:21}:"("
// DIAG-NEXT: fix-it:"{{.*}}":{15:22-15:22}:" as unsafe *Node)"
// DIAG-NEXT: {{.*}}:15:21: note [I900N]: cast it to 'unsafe *Node' first, then reinterpret that raw pointer as 'unsafe *i32'
// DIAG: {{.*}}:16:13: error [SC023E]: cast to 'unsafe *i32' requires an unsafe context
// DIAG: {{.*}}:18:21: error [SC091E]: cannot cast 'unsafe *void' to '*i32?': a raw pointer becomes safe only with its own pointee; reinterpret with 'as unsafe *' first
