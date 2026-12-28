// Every member of an interface is `pub`. The word may be written; `priv` and
// `prot`, on a member or on a group, are S122E with the edit that makes the
// member public. The interface keeps the member as a requirement.

interface Shape {
    fn area(const self) -> f64
    pub fn name(const self) -> string
    priv fn scale(self, by: f64)
    prot fn grow(self)
    priv {
        fn hide(self)
    }
}

pub interface <T> Store {
    priv type Item
    fn at(const self, i: usize) -> T
}

class Free {
    priv fn own(self) { }
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --syntax-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: interface_member_visibility.k:8:5: error [S122E]: 'priv' on a member of an interface: every member of an interface is 'pub'
// CHECK-NEXT: fix-it:"{{.*}}interface_member_visibility.k":{8:5-8:9}:""
// CHECK: interface_member_visibility.k:9:5: error [S122E]: 'prot' on a member of an interface: every member of an interface is 'pub'
// CHECK-NEXT: fix-it:"{{.*}}interface_member_visibility.k":{9:5-9:9}:""
// CHECK: interface_member_visibility.k:10:5: error [S122E]: 'priv' on a member of an interface: every member of an interface is 'pub'
// CHECK-NEXT: fix-it:"{{.*}}interface_member_visibility.k":{10:5-10:9}:"pub"
// CHECK: interface_member_visibility.k:16:5: error [S122E]: 'priv' on a member of an interface: every member of an interface is 'pub'
// CHECK-NEXT: fix-it:"{{.*}}interface_member_visibility.k":{16:5-16:9}:""
