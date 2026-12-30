import self::lib::*

// Equal strings are one value, so a Widget spelled here is the type lib.k
// names and its functions link: a literal, the empty string, a literal of 300
// bytes, both elements of an array of strings, and a string one struct down.

fn main() -> i32 {
    var a = Widget<Config(1, "sm" "all")>()
    var b = Widget<Config(2, "")>()
    var c = Widget<Config(3, "abcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghij")>()
    var p = Tag<Pair("a" "b", "c" "de")>()
    var d = Deep<Nest("ne" "st")>()
    var t = total_small(a) + total_empty(b) + total_long(c) + total_pair(p) + total_deep(d)
    return (t - 294) as i32
        // (5 + 1) + (0 + 2) + (300 + 3) + (2 * 10 + 3) + 4 - 294 == 44
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 44
