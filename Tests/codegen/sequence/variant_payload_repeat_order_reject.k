// The negative of variant_payload_repeat_order_run.k. A '[x; N]' is built in
// place, one 'x' for each element, so a value written after it and declared
// before it would run first: refused, also where the '[x; N]' is an element of
// another array. The same values in declaration order are fine.

fn step() -> i32 {
    return 1
}

enum Pay {
    Rep { k: i32, a: [i32; 3] },
    Deep { k: i32, a: [[i32; 2]; 2] },
    None
}

fn refused() {
    var p = Pay::Rep { a: [step(); 3], k: step() }
    var q = Pay::Deep { a: [[step(); 2], [step(); 2]], k: step() }
}

fn fine() {
    var p = Pay::Rep { k: step(), a: [step(); 3] }
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s -w -c -o %t.o 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: error
// CHECK: variant_payload_repeat_order_reject.k:17:43: error [SC480E]: this field cannot run in the order written: the elements of a '[x; N]' are built in place, one 'x' each
// CHECK: variant_payload_repeat_order_reject.k:17:27: note [SC480N]: written before it, but declared after it; write the fields in declaration order
// CHECK: variant_payload_repeat_order_reject.k:18:59: error [SC480E]: this field cannot run in the order written
// CHECK: variant_payload_repeat_order_reject.k:18:28: note [SC480N]: written before it, but declared after it
// CHECK-NOT: error
