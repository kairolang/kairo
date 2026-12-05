// Only a global whose initializer must be built in place changes. One
// written in declaration order, or one whose fields can be reordered as
// values, keeps its plain definition, and a constant one its constant
// initialization. The one built in place is a reference bound to its
// storage by a constant initializer, so a read of it is a read of that
// storage, with no load of the reference, and the guards of its build fold
// away at -O2.

class Pin {
    pub var v: i32 = 0
    fn Pin(self) { }
    fn Pin(self, v: i32) { self.v = v }
    @copy fn Pin(self, const other: Self) = delete
    @move fn Pin(self, other: Self) = delete
}

// Declared v, p.
struct PinS { var v: i32; var p: Pin }

struct Ab { var a: i32; var b: i32 }

var count: i32 = 0

fn tick(x: i32) -> i32 {
    count += x
    return x
}

var lit = Ab { b: 2, a: 1 }
var in_order = PinS { v: tick(1), p: Pin(tick(2)) }
var swapped = Ab { b: tick(2), a: tick(1) }
var later = PinS { p: Pin(tick(2)), v: tick(1) }

fn read() -> i32 {
    return later.v + later.p.v
}

fn main() -> i32 {
    return read() + lit.a + in_order.v + swapped.a
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d
// RUN: %kairo %s --emit=llvm-ir -O2 --target=x86_64-linux-gnu --cache-dir %t.d
// RUN: %FileCheck %s --check-prefix=GV < %t.d/global_raw_order_ir.ll
// RUN: %FileCheck %s --check-prefix=PLAIN < %t.d/global_raw_order_ir.ll
// RUN: %FileCheck %s --check-prefix=READ < %t.d/global_raw_order_ir.ll
// RUN: %FileCheck %s --check-prefix=MOD < %t.d/global_raw_order_ir.ll
//
// A constant initializer stays constant; the dynamic ones stay objects of
// the record's type; the one built in place is a constant pointer to its
// storage.
// GV-DAG: @_ZN{{[0-9]+}}global_raw_order_ir3litE = {{.*}}global {{.*}}{ i32 1, i32 2 }
// GV-DAG: @_ZN{{[0-9]+}}global_raw_order_ir8in_orderE = {{.*}}global %
// GV-DAG: @_ZN{{[0-9]+}}global_raw_order_ir7swappedE = {{.*}}global %
// GV-DAG: @_ZN{{[0-9]+}}global_raw_order_ir5laterE = {{.*}}constant ptr @{{[A-Za-z0-9_]*}}__k_gs_later
//
// No storage or build thunk for the globals that need none.
// PLAIN-NOT: __k_gs_lit
// PLAIN-NOT: __k_gs_in_order
// PLAIN-NOT: __k_gs_swapped
// PLAIN-NOT: __kairo_ginit_lit
// PLAIN-NOT: __kairo_ginit_in_order
// PLAIN-NOT: __kairo_ginit_swapped
//
// READ-LABEL: define {{.*}}@_ZN{{[0-9]+}}global_raw_order_ir4readEv(
// READ-NOT: load ptr
// READ-NOT: call
// READ: ret i32
//
// No guard, hold or drop helper of the build is left in the module.
// MOD-NOT: {{(@[A-Za-z0-9_]*|%(struct|union|class)\.)}}__kairo_urg
// MOD-NOT: {{(@[A-Za-z0-9_]*|%(struct|union|class)\.)}}__kairo_urh
// MOD-NOT: {{(@[A-Za-z0-9_]*|%(struct|union|class)\.)}}__kairo_ur_drop
