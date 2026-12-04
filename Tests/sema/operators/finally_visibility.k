// A destructor is always public: 'priv' and 'prot' on 'op finally' are
// rejected with a fix-it that removes the keyword.

class Hidden {
    pub fn Hidden(self) { }
    priv fn op finally(self) { }
}

class Guarded {
    pub fn Guarded(self) { }
    prot fn op finally(self) { }
}

class Gone {
    pub fn Gone(self) { }
    priv fn op finally(self) = delete
}

class <T> Box {
    pub var v: T
    pub fn Box(self, v: T) {
        self.v = v
    }

    prot virtual fn op finally(self) { }
}

class Later {
    pub fn Later(self) { }
    priv fn op finally(self)
}

fn Later::op finally(self) { }

fn main() {
    var h = Hidden()
    var g = Guarded()
    var b = Box<i32>(1)
    var l = Later()
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: {{.*}}:6:5: error [S099E]: a destructor cannot be 'priv'; 'op finally' is always public
// CHECK-NEXT: fix-it:"{{.*}}":{6:5-6:9}:""
// CHECK: {{.*}}:11:5: error [S099E]: a destructor cannot be 'prot'; 'op finally' is always public
// CHECK-NEXT: fix-it:"{{.*}}":{11:5-11:9}:""
// CHECK: {{.*}}:16:5: error [S099E]: a destructor cannot be 'priv'; 'op finally' is always public
// CHECK-NEXT: fix-it:"{{.*}}":{16:5-16:9}:""
// CHECK: {{.*}}:25:5: error [S099E]: a destructor cannot be 'prot'; 'op finally' is always public
// CHECK-NEXT: fix-it:"{{.*}}":{25:5-25:9}:""
// CHECK: {{.*}}:30:5: error [S099E]: a destructor cannot be 'priv'; 'op finally' is always public
// CHECK-NEXT: fix-it:"{{.*}}":{30:5-30:9}:""
