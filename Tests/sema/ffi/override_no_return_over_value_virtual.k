// An override with no `->` over a C++ virtual returning `int` (b.h): SC294E
// with a fix-it inserting the return type.

ffi "c++" import "b.h"

class D derives B {
    override fn val(self) { }
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo -I %S/inputs/override_return_mismatch %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: override_no_return_over_value_virtual.k:7:17: error [SC294E]: 'val' returns 'void', but the C++ virtual it overrides returns 'i32'
// CHECK-NEXT: fix-it:"{{.*}}override_no_return_over_value_virtual.k":{7:26-7:26}:" -> i32"
// CHECK-NEXT: b.h:2:5: note [SC294N]: the C++ virtual it overrides, whose return it must match
// CHECK-NOT: unwrap!
