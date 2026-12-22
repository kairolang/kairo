// A primitive type's name is refused as the name of a declaration wherever
// the parser takes one, and also when a macro makes the declaration: the
// name keeps its kind through the expansion.

type u8 = i32
interface u16 { fn f(self) }
union u32 { var a: i32 }
class u64 { }
enum Payload { A { i8: i32 }, B }
interface Has { type i16 }
eval f64 = 1
const usize: i32 = 1

macro local!(n) { var n = 1 }
macro field!(n) { var n: i32 = 1 }
macro record!(n) { struct n { var a: i32 } }
macro variant!(n) { enum Made { n, Q } }
macro alias!(n) { type n = i32 }
macro param!(n) { fn <n> made() -> i32 { return 0 } }
macro written!() { eval isize = 1 }

class Holder { field!(bool) }
record!(char)
variant!(byte)
alias!(i32)
param!(i64)
written!()

fn main() -> i32 {
    local!(f32)
    // a name that spells no type is no error
    local!(#f32)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: positions.k:5:6: error [SC331E]: type alias name 'u8'
// CHECK: positions.k:6:11: error [SC331E]: interface name 'u16'
// CHECK: positions.k:7:7: error [SC331E]: union name 'u32'
// CHECK: positions.k:8:7: error [SC331E]: class name 'u64'
// CHECK: positions.k:9:20: error [SC331E]: field name 'i8'
// CHECK: positions.k:10:22: error [SC331E]: type alias name 'i16'
// CHECK: positions.k:11:6: error [SC331E]: variable name 'f64'
// CHECK: positions.k:12:7: error [SC331E]: variable name 'usize'
// CHECK: positions.k:22:{{[0-9]+}}: error [SC331E]: field name 'bool'
// CHECK: positions.k:23:{{[0-9]+}}: error [SC331E]: struct name 'char'
// CHECK: positions.k:24:{{[0-9]+}}: error [SC331E]: enum variant name 'byte'
// CHECK: positions.k:25:{{[0-9]+}}: error [SC331E]: type alias name 'i32'
// CHECK: positions.k:26:{{[0-9]+}}: error [SC331E]: generic parameter name 'i64'
// CHECK: positions.k:27:{{[0-9]+}}: error [SC331E]: variable name 'isize'
// CHECK: positions.k:30:{{[0-9]+}}: error [SC331E]: variable name 'f32'
