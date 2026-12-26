// On Arm, C passes a struct of one to four floats in floating-point registers.
// A generic function calls a C pointer by that rule for each record it is used
// with: one at file scope, one nested in a generic record, and a pack's.
// REQUIRES: sysroot-aarch64-windows-msvc
// RUN: %kairo %s --target=aarch64-windows-msvc --emit=llvm-ir -c -O1 --emit-scope=inputs -o %t.ll
// RUN: %FileCheck %s --input-file=%t.ll

struct Point {
    var x: f32 = 0.0
    var y: f32 = 0.0

    fn Point(self, x: f32, y: f32) {
        self.x = x
        self.y = y
    }
}

struct <T> Grid {
    struct Cell {
        var a: T
        var b: T

        fn Cell(self, a: T, b: T) {
            self.a = a
            self.b = b
        }
    }

    var size: T
}

struct <T> Ops {
    var next: unsafe fn(T) -> T
}

@no_inline
fn <T> apply(o: unsafe *Ops<T>, v: T) -> T {
    return unsafe (o->next)(v)
}

@no_inline
fn <...T> spread(f: unsafe fn(T...) -> Point, ...v: T) -> Point {
    return f(v...)
}

ffi "c" fn points() -> unsafe *Ops<Point>
ffi "c" fn cells() -> unsafe *Ops<Grid<f32>::Cell>
ffi "c" fn turn(p: Point) -> Point

// CHECK-COUNT-3: {{call|invoke}} {{.*}} %{{[0-9a-z.]+}}([2 x float] %
@export("use_all")
fn use_all() -> f32 {
    var p = apply(points(), Point(1.0, 2.0))
    var c = apply(cells(), Grid<f32>::Cell(1.0, 2.0))
    return p.x + c.a + spread(turn, p).y
}

fn main() { }
