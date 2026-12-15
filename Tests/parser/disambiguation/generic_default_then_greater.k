// The `>` after a parameter's default closes the list when a declaration
// follows it, whatever `>` comes later on the line. A cast in a list read on
// speculation does not turn two comparisons into arguments.

eval CAP: i32 = 4
fn <eval N: i32 = CAP> big(x: i32) -> bool = x > N
fn <eval N: i32 = 4> over(x: i32) -> bool requires N > 3 { return x > N }
class <eval B: bool> Flag { fn Flag(self) { }
    fn get(const self) -> i32 { return if B => 1 else => 0 } }
type <eval N: usize = 4> Wide = Flag<N > 3>
class <eval N: i32 = 5, eval B: bool = N > 3> Both { fn Both(self) { }
    fn get(const self) -> i32 { return if B => N else => 0 } }

struct S { var f: i32 }

fn main() -> i32 {
    var a = S { f: 1 }
    var n: usize = 5
    var c = 9
    var r = if big<4>(5) => 1 else => 0                            // 1
    r += if over<4>(5) => 2 else => 0                              // 2
    r += Wide<9>().get() * 4 + Wide<2>().get() * 100               // 4
    r += Both<>().get()                                           // 5
    r += if a.f < n as i32 && c > (3) => 8 else => 0               // 8
    return r                                                       // 20
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo -w %s -o %t.exe
// RUN: %t.exe; test $? -eq 20
