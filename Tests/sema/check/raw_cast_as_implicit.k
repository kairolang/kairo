// A cast to a raw pointer needs an unsafe context exactly when it does what
// no implicit conversion does: another pointee, dropping `const`, base to
// derived. Adding `const`, `unsafe *void` and derived to base need none.

class B { pub var a: i32 = 0 }
class C { pub var b: i32 = 0 }
class D derives B, C {}

fn accepted(p: unsafe *u8, pp: unsafe *unsafe *u8, d: unsafe *D) {
    var a = p as unsafe *const u8
    var v = p as unsafe *void
    var cv = p as unsafe *const void
    var l = pp as unsafe *const unsafe *u8
    var b = d as unsafe *B
    var c = d as unsafe *C
    var n = &null as unsafe *u8
}

fn refused(p: unsafe *u8, k: unsafe *const u8, v: unsafe *void, pp: unsafe *unsafe *u8,
           b: unsafe *B, c: unsafe *C) {
    var a = k as unsafe *u8
    var t = v as unsafe *u8
    var w = k as unsafe *void
    var l = pp as unsafe *unsafe *const u8
    var d = b as unsafe *D
    var e = c as unsafe *D
    var i = 0 as unsafe *u8
    var f = p as unsafe *i32
}

fn function_pointer(f: unsafe fn (i32) -> i32) {
    var same = f as unsafe fn (i32) -> i32
    var erased = f as unsafe *void
}

fn nullable_accepted(p: (unsafe *u8)?, d: unsafe *D) {
    var a = p as (unsafe *const u8)?
    var v = p as (unsafe *void)?
    var c = d as (unsafe *C)?
}

fn nullable_refused(k: (unsafe *const u8)?, c: unsafe *C) {
    var a = k as (unsafe *u8)?
    var d = c as (unsafe *D)?
}

fn <T> generic_accepted(p: unsafe *T) {
    var v = p as unsafe *void
    var k = p as unsafe *const T
}

fn <T> generic_refused(p: unsafe *T, q: unsafe *u8) {
    var i = p as unsafe *i32
    var t = q as unsafe *T
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only -A SC226W --cmax-errors=0 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error [" --implicit-check-not="warning ["
// DIAG: {{.*}}:21:13: error [SC023E]: cast to 'unsafe *u8' requires an unsafe context
// DIAG: {{.*}}:22:13: error [SC023E]: cast to 'unsafe *u8' requires an unsafe context
// DIAG: {{.*}}:23:13: error [SC023E]: cast to 'unsafe *void' requires an unsafe context
// DIAG: {{.*}}:24:13: error [SC023E]: cast to 'unsafe *unsafe *const u8' requires an unsafe context
// DIAG: {{.*}}:25:13: error [SC023E]: cast to 'unsafe *D' requires an unsafe context
// DIAG: {{.*}}:26:13: error [SC023E]: cast to 'unsafe *D' requires an unsafe context
// DIAG: {{.*}}:27:13: error [SC023E]: cast to 'unsafe *u8' requires an unsafe context
// DIAG: {{.*}}:28:13: error [SC023E]: cast to 'unsafe *i32' requires an unsafe context
// DIAG: {{.*}}:32:{{[0-9]+}}: warning [SC031W]: redundant cast
// DIAG: fix-it:
// DIAG: {{.*}}:33:{{[0-9]+}}: error [SC026E]: only a pointer or an integer can be cast to 'unsafe *void'
// DIAG: {{.*}}:43:13: error [SC023E]: cast to 'unsafe *u8?' requires an unsafe context
// DIAG: {{.*}}:44:13: error [SC023E]: cast to 'unsafe *D?' requires an unsafe context
// DIAG: {{.*}}:53:13: error [SC023E]: cast to 'unsafe *i32' requires an unsafe context
// DIAG: {{.*}}:54:13: error [SC023E]: cast to 'unsafe *T' requires an unsafe context
