// `x in (a..b)` and `x in (a..=b)`: the containment `op in` on a range.
// Half-open excludes the end, inclusive takes it; `a..a` is empty, `a..=a`
// holds `a`, and a range whose end is below its begin holds nothing. The
// parentheses are needed: `in` binds tighter than `..` (operators.mdx).

fn main() -> i32 {
    var x = 5
    if !(x in (0..10)) {
        return 10
    }

    if !(x in (0..=10)) {
        return 11
    }

    if 10 in (0..10) {
        return 12
    }

    if !(10 in (0..=10)) {
        return 13
    }

    if !(0 in (0..10)) {
        return 14
    }

    if -1 in (0..10) {
        return 15
    }

    if 3 in (3..3) {
        return 16
    }

    if !(3 in (3..=3)) {
        return 17
    }

    if 5 in (10..0) {
        return 18
    }

    if 5 in (10..=0) {
        return 19
    }

    // the type's last value: the inclusive end is compared, never stepped past
    var lo: u8 = 0
    var hi: u8 = 255
    if !(hi in (lo..=hi)) {
        return 20
    }

    if hi in (lo..hi) {
        return 21
    }

    var n: usize = 10
    var i: usize = 3
    if !(i in (0..n)) || n in (i..n) {
        return 22
    }

    var big: i64 = 5000000000
    if !(big in (0..big + 1)) || big in (0..big) {
        return 23
    }

    // a range value still iterates after a containment test
    var r   = 0..4
    var sum = 0
    if !(2 in r) || 4 in r {
        return 24
    }

    for k in r {
        sum += k
    }

    if sum != 6 {
        return 25
    }

    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.d
// RUN: %t.o2.exe
