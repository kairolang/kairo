// A Pattern answers with the start and length of a match, or null on a miss.
// A pattern written outside the library (a run of ASCII digits) drives every
// search that takes a Pattern, and the miss sentinel of the byte scanners is
// not part of the public surface.

import std::io

static fails: i32 = 0

fn ck(ok: bool, id: i32) {
    if !ok {
        io::println(f"FAIL {id}")
        fails += 1
    }
}

fn is_digit(b: u8) -> bool {
    return b >= 0x30 && b <= 0x39
}

/// The longest run of digits that starts at the first digit found.
struct Digits {
    var min: usize
}

extend Digits impl Pattern {
    fn find_in(const self, const hay: string, from: usize) -> (usize, usize)? {
        var n = hay.size()
        var i = from
        while i < n {
            if is_digit(hay.data()[i]) {
                var j = i
                while j < n && is_digit(hay.data()[j]) {
                    j += 1
                }

                if j - i >= self.min {
                    return (i, j - i)
                }

                i = j
            } else {
                i += 1
            }
        }

        return null
    }

    fn rfind_in(const self, const hay: string, to: usize) -> (usize, usize)? {
        var j = to
        if j > hay.size() {
            j = hay.size()
        }

        while j > 0 {
            if is_digit(hay.data()[j - 1]) {
                var i = j
                while i > 0 && is_digit(hay.data()[i - 1]) {
                    i -= 1
                }

                if j - i >= self.min {
                    return (i, j - i)
                }

                j = i
            } else {
                j -= 1
            }
        }

        return null
    }
}

fn main() -> i32 {
    var d  = Digits { min: 1 }
    var d3 = Digits { min: 3 }
    var s  = "ab12cd345ef6"

    var r? = d.find_in(s, 0)
    ck(r? && r.0 == 2 && r.1 == 2, 1)
    r = d3.find_in(s, 0)
    ck(r? && r.0 == 6 && r.1 == 3, 2)
    r = d.rfind_in(s, s.size())
    ck(r? && r.0 == 11 && r.1 == 1, 3)
    r = d3.find_in(s, 7)
    ck(r == null, 4)
    r = d.find_in(s, 99)
    ck(r == null, 5)

    var d4 = Digits { min: 4 }
    ck(d in s && !(d4 in s), 10)
    ck(s.contains(d3) && !"abc".contains(d), 11)
    ck((s.find(d) ?? 99) == 2 && (s.rfind(d3) ?? 99) == 6, 12)
    ck(s.find(d4) == null, 13)
    ck(s.count(d) == 3 && s.count(d3) == 1, 14)
    ck("12ab".starts_with(d) && !"ab12".starts_with(d), 15)
    ck("ab12".ends_with(d) && !"12ab".ends_with(d), 16)
    ck(
        ("123x".strip_prefix(d) ?? "?") == "x" && "x123".strip_prefix(d) == null,
        17,
    )

    ck(("x123".strip_suffix(d) ?? "?") == "x", 18)
    ck(s.replace(d, "#") == "ab#cd#ef#", 19)
    ck(s.trim_matches(d) == "ab12cd345ef" && "1a2".trim_matches(d) == "a", 20)

    var parts = ""
    for p in s.split(d) {
        parts.push_string(p)
        parts.push('|')
    }

    ck(parts == "ab|cd|ef||", 21)

    var back = ""
    for p in s.rsplit(d3) {
        back.push_string(p)
        back.push('|')
    }

    ck(back == "ef6|ab12cd|", 22)

    var once? = s.split_once(d)
    ck(once? && once.0 == "ab" && once.1 == "cd345ef6", 23)
    once = s.rsplit_once(d3)
    ck(once? && once.0 == "ab12cd" && once.1 == "ef6", 24)
    ck("abc".split_once(d) == null, 25)

    if fails == 0 {
        io::println("ok")
    }

    return fails
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.d
// RUN: %t.o2.exe | %FileCheck %s --match-full-lines
// CHECK: ok
