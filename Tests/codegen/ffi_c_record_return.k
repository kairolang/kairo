// An `ffi "c"` function returning a struct C receives as written draws no
// C890W; a struct with a constructor does.
// REQUIRES: sysroot-x86_64-linux-gnu
// RUN: %kairo %s --target=x86_64-linux-gnu -c -o %t.o 2>&1 | %FileCheck %s --implicit-check-not=C890W

@layout(c)
struct Point {
    var x: f32
    var y: f32
}

struct Count {
    var n: i32
}

@layout(c)
struct Built {
    var n: i32

    fn Built(self) {
        self.n = 1
    }
}

ffi "c" fn make_point() -> Point {
    return Point { x: 1.0, y: 2.0 }
}

ffi "c" fn declared_count() -> Count

ffi "c" {
    fn blocked_point() -> Point
}

// CHECK: :[[@LINE+1]]:{{[0-9]+}}: warning [C890W]: 'make_built'
ffi "c" fn make_built() -> Built {
    return Built()
}
