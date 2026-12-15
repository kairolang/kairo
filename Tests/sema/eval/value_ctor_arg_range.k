// An integer out of the range of an eval constructor's parameter is an error
// in a value argument. The conversion would cut it.
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s

struct Cell {
    var x: u8
    eval fn Cell(self, a: u8) { self.x = a }
}
class <eval V: Cell> At { fn At(self) { } }

fn main() -> i32 {
    var a = At<Cell(255)>()
    // CHECK-NOT: error
    // CHECK: value_ctor_arg_range.k:[[#@LINE+1]]:{{[0-9]+}}: error [SC192E]: {{.*}}this argument is 300, which a 'u8' cannot hold
    var b = At<Cell(300)>()
    // CHECK-NOT: error
    return 0
}
