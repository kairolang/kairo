// `offsetof S.f` of a zero-sized field in a record the compiler cannot lay
// out (a base, a virtual method, a field of an imported C type) is SC441E:
// the backend's offset there is the field's wrapper's, not its address. A
// sized field of such a record keeps the backend's offset, and the object
// form is the address.
// RUN: { %kairo %s -o %t.exe 2>&1 || true; } | %FileCheck %s --implicit-check-not=SC441E

ffi "c" import "time.h"

struct Marker { }
class Base { var b: u32 = 0 }
class D derives Base { var z: Marker; var k: u8 = 0 }
class V {
    var z: Marker
    var k: u8     = 0
    virtual fn f(self) -> i32 = 1
}

struct Stamp { var t: tm; var m: Marker }

fn main() -> i32 {
    // CHECK-DAG: zst_offsetof_layout_unknown.k:[[@LINE+1]]:{{[0-9]+}}: error [SC441E]: the offset of the zero-sized field 'z' is not known here
    var a = offsetof D.z
    // CHECK-DAG: zst_offsetof_layout_unknown.k:[[@LINE+1]]:{{[0-9]+}}: error [SC441E]: the offset of the zero-sized field 'z' is not known here
    var b = offsetof V.z
    // CHECK-DAG: zst_offsetof_layout_unknown.k:[[@LINE+1]]:{{[0-9]+}}: error [SC441E]: the offset of the zero-sized field 'm' is not known here
    var c = offsetof Stamp.m
    var e = offsetof D.k
    var d = D()
    var f = offsetof d.z
    return 0
}
