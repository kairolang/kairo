// A fixed array as a generic value parameter. The argument is a list, a
// repeated value or an `eval` constant; in the body it is an array like any
// other: indexed, measured, walked and passed on.
struct Step {
    var at: i32
    var by: i32
}

eval fn twice(x: i32) -> i32 { return x * 2 }

eval TAPS: [i32; 3] = [1, 2, 3]
eval MADE: [i32; 2] = [twice(4), 1]

class <eval A: [i32; 3]> Table {
    fn Table(self) { }
    fn at(const self, i: usize) -> i32 { return A[i] }
    fn sum(const self) -> i32 {
        var r = 0
        for x in A {
            r += x
        }
        return r
    }
}

fn total(const a: [i32; 3]) -> i32 { return a[0] + a[1] + a[2] }
fn <eval A: [i32; 3]> passed() -> i32 { return total(A) + Table<A>().at(0) }
fn <eval N: usize, eval A: [u8; N]> last() -> i32 { return A[N - 1] }
fn <eval N: usize, eval A: [u8; N]> added() -> i32 {
    var r = 0
    for var i: usize = 0; i < N; ++i {
        r += A[i]
    }
    return r
}
fn <eval S: [Step; 2]> steps() -> i32 { return S[1].at * S[1].by }
fn <eval G: [[i32; 2]; 2]> corner() -> i32 { return G[1][0] }
fn <eval M: [i32; 2]> made() -> i32 { return M[0] + M[1] }
fn <T, eval A: [T; 2]> second() -> T { return A[1] }

fn main() -> i32 {
    var t: Table<[1, 2, 3]> = Table<TAPS>()                        // one type
    var r                   = t.sum() + t.at(2)                    // 6 + 3
    r += passed<[2; 3]>()                                          // 6 + 2
    r += last<4, [9, 8, 7, 6]>()                                   // 6
    r += steps<[Step { at: 1, by: 1 }, Step { at: 2, by: 5 }]>()   // 10
    r += corner<[[1, 2], [3, 4]]>()                                // 3
    r += made<MADE>()                                              // 9
    r += second<i32, [0, 5]>()                                     // 5
    r += added<4, [9, 8, 7, 6]>()                                  // 30
    return r                                                       // 80
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 80
