// `sizeof T` and `alignof T` as a generic value argument, as an array length
// and as a constant: the number where the type is a builtin, a pointer or an
// array of those, and the instance's for a type parameter.
struct Pair {
    var a: i64
    var b: i32
}

struct Empty { }

eval WORD         = sizeof i32
eval LINE: usize  = sizeof i64 * 2

class <eval N: usize> Buf {
    fn Buf(self) { }
    fn size(const self) -> i32 { return N as i32 }
}

class <T> Slot {
    var bytes: [u8; sizeof T]
    fn Slot(self) {
        for var i: usize = 0; i < sizeof T; ++i {
            self.bytes[i] = 1
        }
    }
    fn count(const self) -> i32 { return self.bytes.size() as i32 }
    fn wide(const self) -> Buf<(sizeof T * 2)> { return Buf<(sizeof T * 2)>() }
}

struct Holds { var raw: [u8; sizeof Later] }
struct Later { var a: i32  var b: i32 }

fn <T> size() -> Buf<sizeof T> { return Buf<sizeof T>() }
fn <T> align() -> i32 { return Buf<alignof T>().size() }
fn <T> room() -> i32 {
    var tmp: [u8; sizeof T]
    return tmp.size() as i32
}
fn <T, eval N: usize> row() -> i32 { return Buf<sizeof [T; N]>().size() }

fn main() -> i32 {
    // one type for equal values
    var a: Buf<4>    = Buf<sizeof i32>()
    var b: Buf<4>    = size<f32>()
    var c: Buf<WORD> = Buf<4>()
    var d: Buf<16>   = Buf<LINE>()
    var e: Buf<2>    = Buf<alignof u16>()
    var f: Buf<12>   = Buf<sizeof [i32; 3]>()
    var g: Buf<16>   = Slot<i64>().wide()
    var r            = a.size() + b.size() + c.size() + d.size() // 4 + 4 + 4 + 16
    r += e.size() + f.size() + g.size()                          // 2 + 12 + 16
    r += Buf<sizeof Pair>().size() + size<Pair>().size()         // 16 + 16
    r += align<Pair>() + align<u8>()                             // 8 + 1
    r += room<i32>() + room<Pair>()                              // 4 + 16
    r += Slot<u16>().count() + row<i16, 3>()                     // 2 + 6
    r += Buf<(sizeof Empty + 1)>().size()                        // 1
    r += (sizeof Holds) as i32                                   // 8
    return r                                                     // 136
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 136
