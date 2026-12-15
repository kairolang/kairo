// A quoted `?` char pads to the width as a quoted string does: the width counts the quotes and escapes, in code
// points, with the fill and alignment of the spec; the unquoted char paths are unchanged. An f-string hole may not
// reach every spec, so the packed word is built by hand (layout: Lib/builtin/fmt/fmt_buf.k).

import builtin::fmt::fmt_buf::FmtBuf
import std::io::*

var CODE: i32 = 0

fn eq(const got: string, const want: string, id: i32, const name: string) {
    if !(got == want) {
        println(f"FAIL {name}: got [{got}] want [{want}]")
        if CODE == 0 {
            CODE = id
        }
    }
}

// width | fill << 32 | align << 53 | flags << 57 (flags: 16 '?'; align: 1 <, 2 >, 3 ^)
fn spec(width: u64, fill: u64, align: u64, flags: u64) -> u64 {
    return width | (fill << 32) | (align << 53) | (flags << 57)
}

fn char_case(c: char, sp: u64) -> string {
    var f = FmtBuf()
    f.put_char(c, sp)
    return f.finish()
}

fn quoted() {
    eq(char_case('a', spec(0, 0, 0, 16)), "'a'", 1, "quoted, no width")
    eq(char_case('a', spec(6, 0, 0, 16)), "'a'   ", 1, "width 6, default left")
    eq(char_case('a', spec(6, 0, 1, 16)), "'a'   ", 1, "width 6 left")
    eq(char_case('a', spec(6, 0, 2, 16)), "   'a'", 1, "width 6 right")
    eq(
        char_case('a', spec(7, 42, 3, 16)),
        "**'a'**",
        1,
        "width 7 centre, fill *",
    )

    eq(
        char_case('a', spec(2, 0, 2, 16)),
        "'a'",
        1,
        "width below the quoted length",
    )

    eq(
        char_case('a', spec(3, 0, 2, 16)),
        "'a'",
        1,
        "width equal to the quoted length",
    )

    eq(
        char_case('\n', spec(6, 45, 2, 16)),
        "--'\\n'",
        2,
        "a control escape counts",
    )

    eq(
        char_case('\'', spec(6, 0, 2, 16)),
        "  '\\''",
        2,
        "the quote escape counts",
    )

    eq(
        char_case('\\', spec(5, 0, 2, 16)),
        " '\\\\'",
        2,
        "the backslash escape counts",
    )

    eq(
        char_case('"', spec(5, 0, 2, 16)),
        "  '\"'",
        2,
        "a double quote is not escaped",
    )

    eq(
        char_case('é', spec(5, 9731, 2, 16)),
        "☃☃'é'",
        3,
        "two-byte char, multi-byte fill",
    )

    eq(char_case('☃', spec(5, 0, 1, 16)), "'☃'  ", 3, "three-byte char")
    eq(char_case('😀', spec(5, 0, 1, 16)), "'😀'  ", 3, "four-byte char")

    var f = FmtBuf()
    f.put_char('é', spec(5, 9731, 3, 16))
    ck_counts(f, 10, 5, 4)
}

fn ck_counts(const f: FmtBuf, bytes: usize, cps: usize, id: i32) {
    if f.len != bytes || f.cp_len != cps {
        println(f"FAIL counters: len {f.len} cp_len {f.cp_len}")
        if CODE == 0 {
            CODE = id
        }
    }
}

fn unquoted() {
    eq(char_case('a', 0), "a", 5, "no spec")
    eq(char_case('a', spec(4, 0, 0, 0)), "a   ", 5, "width 4, default left")
    eq(char_case('a', spec(4, 42, 2, 0)), "***a", 5, "width 4 right, fill *")
    eq(char_case('a', spec(5, 42, 3, 0)), "**a**", 5, "width 5 centre, fill *")
    eq(
        char_case('é', spec(3, 0, 2, 0)),
        "  é",
        5,
        "multi-byte, width counts code points",
    )

    eq(char_case('\n', spec(0, 0, 0, 0)), "\n", 5, "a raw newline, no escape")
}

fn spill() {
    var f = FmtBuf()
    for var i: usize = 0; i < 120; i += 1 {
        f.text("x".data(), 1, 1)
    }

    f.put_char('a', spec(200, 0, 2, 16))
    ck_counts(f, 320, 320, 6)
    var s = f.finish()
    var ok = s.size() == 320
        && s[119] == 'x'
        && s[120] == ' '
        && s[316] == ' '
        && s[317] == '\''
        && s[318] == 'a'
        && s[319] == '\''
    if !ok {
        println("FAIL spill content")
        if CODE == 0 {
            CODE = 6
        }
    }
}

fn main() -> i32 {
    quoted()
    unquoted()
    spill()
    if CODE == 0 {
        println("ok")
    }

    return CODE
}

// --- lit wiring ---
// RUN: rm -rf %t.d %t.exe %t.o2.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.d
// RUN: %t.o2.exe | %FileCheck %s
// CHECK-NOT: FAIL
// CHECK: ok
