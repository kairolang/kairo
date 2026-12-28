// A generic record nested in another, made of a record its instance picks: no
// list of its fields' types tells whether C passes it in floating-point
// registers, so a C pointer that takes it by value is refused.
// REQUIRES: sysroot-aarch64-windows-msvc
// RUN: { %kairo %s --target=aarch64-windows-msvc -c -o %t.o 2>&1 || true; } | %FileCheck %s

struct Point {
    var x: f32
    var y: f32
}

struct <T> Grid {
    struct Cell {
        var at: T

        fn Cell(self, at: T) {
            self.at = at
        }
    }

    var size: i32
}

struct <T> Ops {
    var next: unsafe fn(T) -> T
}

fn <T> apply(o: unsafe *Ops<T>, v: T) -> T {
    return unsafe (o->next)(v)
}

ffi "c" fn cells() -> unsafe *Ops<Grid<Point>::Cell>

// CHECK: error {{.*}}: {{.*}}pass a pointer to it
fn main() {
    apply(cells(), Grid<Point>::Cell(Point { x: 1.0, y: 2.0 }))
}
