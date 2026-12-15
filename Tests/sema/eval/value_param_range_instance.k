// A value that substitution or deduction puts in a generic value parameter is
// in the parameter's range, as a written one is.
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s

class <eval N: u8> Small {
    fn Small(self) { }
    fn n(const self) -> i32 { return N as i32 }
}
class <eval N: i32> Buf { fn Buf(self) { } }
type <eval N: i32> Alias = Small<N>

fn <eval N: i32> inner() -> i32 { return Small<N>().n() }
fn <eval N: u8> deduced(const x: Buf<N>) -> i32 { return N as i32 }

struct Cell {
    var x: u8
    eval fn Cell(self, a: u8) { self.x = a }
}
class <eval V: Cell> At { fn At(self) { } }
fn <eval N: i32> made() { At<Cell(N)>() }

fn main() -> i32 {
    // CHECK-DAG: value_param_range_instance.k:[[#@LINE+1]]:{{[0-9]+}}: error [SC193E]: 'N' is a value parameter of type 'u8', and this argument is 300, which a 'u8' cannot hold
    inner<300>()
    inner<200>()
    // CHECK-DAG: value_param_range_instance.k:[[#@LINE+1]]:{{[0-9]+}}: error [SC193E]: 'N' is a value parameter of type 'u8', and this argument is 301, which a 'u8' cannot hold
    var a = Alias<301>()
    // CHECK-DAG: value_param_range_instance.k:[[#@LINE+1]]:{{[0-9]+}}: error [SC063E]
    deduced(Buf<300>())
    deduced(Buf<200>())
    // CHECK-DAG: value_param_range_instance.k:[[#@LINE+1]]:{{[0-9]+}}: error [SC193E]: 'V' is a value parameter of type 'Cell', and this argument is 300, which a 'u8' cannot hold
    made<300>()
    made<7>()
    return 0
}
