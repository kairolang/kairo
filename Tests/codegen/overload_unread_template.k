// A C++ template with a parameter whose type only C++ can read is not callable
// from Kairo. Where C++ keeps it for the arguments and it takes one of them
// better than the overload the call selects, C++ never calls that overload:
// SC517E, with a note at each of the two (overload_unread_template_run.k has the
// calls of the same sets that stand).

ffi "c++" import "./overload_unread_template.hh"

fn main() -> i32 {
    var h: i16 = 1
    var n: i32 = 1
    var o = Obj()
    var s = pick(h, h)
    s += wide(h, 1)
    s += each(h, n)
    s += ref(h, h)
    s += o.at(h, h)
    s += Obj(h, h).by
    return s
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='error ['
// CHECK: overload_unread_template.k:13:{{[0-9]+}}: error [SC517E]: C++ does not call the overload of 'pick' that this call selects: a template takes argument 1 better
// CHECK-NEXT: overload_unread_template.hh:16:{{[0-9]+}}: note [SC517N]: this template is not callable from Kairo: only C++ knows its parameter type 'typename same<T>::type'
// CHECK-NEXT: overload_unread_template.hh:17:{{[0-9]+}}: note [SC517N]: the selected overload converts argument 1 to 'i64'
// CHECK-NEXT: note [I900N]: to call the selected overload, convert the arguments to its parameter types with 'as'; to call the template, call it from a C++ function in the header
// CHECK: :14:{{[0-9]+}}: error [SC517E]: C++ does not call the overload of 'wide'
// CHECK: :15:{{[0-9]+}}: error [SC517E]: C++ does not call the overload of 'each'
// CHECK: :16:{{[0-9]+}}: error [SC517E]: C++ does not call the overload of 'ref'
// CHECK: :17:{{[0-9]+}}: error [SC517E]: C++ does not call the overload of 'at'
// CHECK: :18:{{[0-9]+}}: error [SC517E]: C++ does not call the overload of 'Obj'
