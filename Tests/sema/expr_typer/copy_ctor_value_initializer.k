// `x.copy` with no call as an untyped variable's initializer, x of a
// concrete type with no member `copy`: it names x's copy constructor, and
// the copy check reports it (SC001E), not the typer's callable check. A
// method of the record's own named the same way is a callable (SC094E).

class Odd {
    pub var n: i32

    pub fn Odd(self, n: i32) {
        self.n = n
    }

    pub fn copy(const self, by: i32) -> i32 {
        return self.n + by
    }
}

var g: i32 = 4
var h = g.copy
// CHECK: [[@LINE-1]]:9: error [SC001E]: 'copy' on a 'i32' is its copy constructor, which is not a value; call it, as 'x.copy()'

fn local(i: i32) {
    var f = i.copy
    // CHECK: [[@LINE-1]]:13: error [SC001E]: 'copy' on a 'i32' is its copy constructor, which is not a value; call it, as 'x.copy()'
}

fn paren(i: i32) {
    var f = (i.copy)
    // CHECK: [[@LINE-1]]:14: error [SC001E]: 'copy' on a 'i32' is its copy constructor, which is not a value; call it, as 'x.copy()'
}

fn arrow(p: *i32) {
    var f = p->copy
    // CHECK: [[@LINE-1]]:13: error [SC001E]: 'copy' on a 'i32' is its copy constructor, which is not a value; call it, as 'x.copy()'
}

fn method(const o: Odd) {
    var f = o.copy
    // CHECK: [[@LINE-1]]:13: error [SC094E]: 'o.copy' is a function, not a value here; call it
    // CHECK: note {{.*}}'copy' is declared here
}

fn main() {}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// RUN: rm -rf %t.d
// RUN: { %kairo %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --check-prefix=BUILD --implicit-check-not=CL001E --implicit-check-not=I011W --implicit-check-not=I003E
// BUILD: error [SC001E]: 'copy' on a 'i32' is its copy constructor
