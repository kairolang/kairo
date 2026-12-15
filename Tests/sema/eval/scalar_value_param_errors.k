class <eval B: bool> Flag { }
class <eval F: f32> Gain { }
class <eval U: u8> Small { }
class <eval X: byte> Raw { }
class <eval C: char> Code { }
fn <eval N: bool> pick() -> i32 { return 1 }

eval WIDE: f64 = 1.5

fn main() -> i32 {
    var a = Flag<1>()
    var b = Flag<1.5>()
    var c = Gain<true>()
    var d = Gain<WIDE>()
    var e = Gain<1e300>()
    var f = Small<300>()
    var g = Small<-1>()
    var h = Raw<256>()
    var i = Code<true>()
    var k = pick<2>()
    var l: Gain<0.0> = Gain<-0.0>()
    var m: [i32; 1.5 < 2.0]
    return 0
}

fn mixed(a: Flag<true>) {
    var b: Flag<false> = a
}

// A value argument must be a value of its parameter's type: an integer is no
// `bool`, an f64 constant no f32, and a literal has to fit. A float names its
// type by its bits, so -0.0 and 0.0 are two.
// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: :11:18: error [SC028E]: 'B' is a value parameter of type 'bool', and this argument is an integer, not a 'bool'
// CHECK-DAG: :12:18: error [SC028E]: 'B' is a value parameter of type 'bool', and this argument is a float, not a 'bool'
// CHECK-DAG: :13:18: error [SC028E]: 'F' is a value parameter of type 'f32', and this argument is a 'bool', not a 'f32'
// CHECK-DAG: :14:18: error [SC028E]: 'F' is a value parameter of type 'f32', and this argument is a 'f64', not a 'f32'
// CHECK-DAG: :15:18: error [SC193E]: 'F' is a value parameter of type 'f32', and this argument is 1e300, which a 'f32' cannot hold
// CHECK-DAG: :16:19: error [SC193E]: 'U' is a value parameter of type 'u8', and this argument is 300, which a 'u8' cannot hold
// CHECK-DAG: :17:19: error [SC193E]: 'U' is a value parameter of type 'u8', and this argument is -1, which a 'u8' cannot hold
// CHECK-DAG: :18:17: error [SC193E]: 'X' is a value parameter of type 'byte', and this argument is 256, which a 'byte' cannot hold
// CHECK-DAG: :19:18: error [SC028E]: 'C' is a value parameter of type 'char', and this argument is a 'bool', not a 'char'
// CHECK-DAG: :20:13: error [{{.*}}
// CHECK-DAG: :21:24: error [SC028E]: cannot convert 'Gain<-0.0>' to 'Gain<0.0>'
// CHECK-DAG: :22:18: error [SC407E]: an array length must be an integer; this is 'bool'
// CHECK-DAG: :27:26: error [SC028E]: cannot convert 'Flag<true>' to 'Flag<false>'
