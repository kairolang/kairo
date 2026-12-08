// A missing member and an unknown type name get a "did you mean" note: a
// misspelled field, a misspelled method, a misspelled type name, and a type
// name that differs only in case. A constructor is never offered after `.`.

class Circle {
    pub var radius: f64
    pub fn Circle(self, r: f64) { self.radius = r }
    pub fn area(const self) -> f64 { return self.radius * self.radius * 3.0 }
}

fn field(c: Circle) -> f64 {
    return c.raduis
}

fn method(c: Circle) -> f64 {
    return c.arae()
}

fn type_name() -> f64 {
    var c: Circel = Circle(1.0)
    return 0.0
}

fn type_case() -> f64 {
    var c: circle = Circle(2.0)
    return 0.0
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not=R078N
// CHECK:      did_you_mean_members.k:12:14: error [R025E]: no member named 'raduis' in 'Circle'
// CHECK-NEXT: fix-it:"{{.*}}did_you_mean_members.k":{12:14-12:20}:"radius"
// CHECK-NEXT: did_you_mean_members.k:12:14: note [R078N]: did you mean 'radius'?
// CHECK-NEXT: did_you_mean_members.k:6:13: note [R078N]: 'radius' is declared here
// CHECK:      did_you_mean_members.k:16:14: error [R025E]: no member named 'arae' in 'Circle'
// CHECK-NEXT: fix-it:"{{.*}}did_you_mean_members.k":{16:14-16:18}:"area"
// CHECK-NEXT: did_you_mean_members.k:16:14: note [R078N]: did you mean 'area'?
// CHECK-NEXT: did_you_mean_members.k:8:12: note [R078N]: 'area' is declared here
// CHECK:      did_you_mean_members.k:20:12: error [R021E]: unknown type name 'Circel'
// CHECK-NEXT: fix-it:"{{.*}}did_you_mean_members.k":{20:12-20:18}:"Circle"
// CHECK-NEXT: did_you_mean_members.k:20:12: note [R078N]: did you mean 'Circle'?
// CHECK-NEXT: did_you_mean_members.k:5:7: note [R078N]: 'Circle' is declared here
// CHECK:      did_you_mean_members.k:25:12: error [R021E]: unknown type name 'circle'
// CHECK-NEXT: fix-it:"{{.*}}did_you_mean_members.k":{25:12-25:18}:"Circle"
// CHECK-NEXT: did_you_mean_members.k:25:12: note [R078N]: did you mean 'Circle'?
// CHECK-NEXT: did_you_mean_members.k:5:7: note [R078N]: 'Circle' is declared here
