// A deleted function takes part in overload resolution, and a call that
// selects it is an error at the call, with a note at the `= delete`: a
// struct's or a class's deleted default constructor, and a deleted free
// overload. A call that selects a live overload of the same name is fine.

struct Q {
    var x: i32 = 1
    fn Q(self) = delete
    fn Q(self, v: i32) { self.x = v }
}

class C {
    pub var x: i32
    fn C(self) = delete
    pub fn C(self, v: i32) { self.x = v }
}

fn pick(v: i32) -> i32 { return v }
fn pick(v: bool) -> i32 = delete

fn main() -> i32 {
    var q = Q()
    var c = C()
    var ok_q = Q(2)
    var ok_c = C(3)
    return q.x + c.x + ok_q.x + ok_c.x + pick(1) + pick(true)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: call_deleted_overload.k:22:13: error [SC250E]: 'Q' cannot be called: the selected overload is deleted
// CHECK-NEXT: call_deleted_overload.k:8:5: note [SC250N]: 'Q' is declared '= delete' here
// CHECK: call_deleted_overload.k:23:13: error [SC250E]: 'C' cannot be called: the selected overload is deleted
// CHECK-NEXT: call_deleted_overload.k:14:5: note [SC250N]: 'C' is declared '= delete' here
// CHECK: call_deleted_overload.k:26:52: error [SC250E]: 'pick' cannot be called: the selected overload is deleted
// CHECK-NEXT: call_deleted_overload.k:19:1: note [SC250N]: 'pick' is declared '= delete' here
// CHECK-NOT: error
