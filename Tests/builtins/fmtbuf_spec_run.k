// The spec word of a put_byte and a quoted put_str, passed to FmtBuf directly: put_byte writes uppercase hex when
// the spec sets the upper flag (and `0X` with the `#` flag), and a `?` string pads to the width, in code points,
// around the quoted and escaped text, with the fill and alignment of the spec. An f-string hole spells neither
// (a byte takes no type letter, `?` stands alone), so the packed word is built by hand (layout: Lib/builtin/fmt/fmt_buf.k).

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

// width | fill << 32 | align << 53 | flags << 57 (flags: 2 '#', 8 upper, 16 '?'; align: 1 <, 2 >, 3 ^)
fn spec(width: u64, fill: u64, align: u64, flags: u64) -> u64 {
    return width | (fill << 32) | (align << 53) | (flags << 57)
}

fn byte_case(b: byte, sp: u64) -> string {
    var f = FmtBuf()
    f.put_byte(b, sp)
    return f.finish()
}

fn str_case(const s: string, sp: u64) -> string {
    var f = FmtBuf()
    f.put_str(s, sp)
    return f.finish()
}

fn bytes() {
    var b: byte = 171
    var c: byte = 15
    eq(byte_case(b, 0), "ab", 1, "byte, no spec")
    eq(byte_case(b, spec(0, 0, 0, 2)), "0xab", 1, "byte #")
    eq(byte_case(b, spec(0, 0, 0, 8)), "AB", 1, "byte upper")
    eq(byte_case(b, spec(0, 0, 0, 10)), "0XAB", 1, "byte # upper")
    eq(byte_case(c, spec(0, 0, 0, 8)), "0F", 1, "byte 15 upper")
    eq(byte_case(b, spec(6, 0, 2, 8)), "    AB", 1, "byte upper, width 6 right")
    eq(
        byte_case(b, spec(6, 42, 1, 8)),
        "AB****",
        1,
        "byte upper, width 6 fill left",
    )
}

fn quoted() {
    eq(str_case("hi", spec(0, 0, 0, 16)), "\"hi\"", 2, "quoted, no width")
    eq(
        str_case("hi", spec(8, 0, 0, 16)),
        "\"hi\"    ",
        2,
        "quoted, width 8, default left",
    )

    eq(
        str_case("hi", spec(8, 0, 2, 16)),
        "    \"hi\"",
        2,
        "quoted, width 8 right",
    )

    eq(
        str_case("hi", spec(8, 42, 3, 16)),
        "**\"hi\"**",
        2,
        "quoted, width 8 centre, fill *",
    )

    eq(
        str_case("hi", spec(3, 0, 2, 16)),
        "\"hi\"",
        2,
        "quoted, width below the quoted length",
    )

    eq(
        str_case("a\"b", spec(8, 0, 2, 16)),
        "  \"a\\\"b\"",
        2,
        "the width counts the escape",
    )

    eq(str_case("\n", spec(6, 45, 2, 16)), "--\"\\n\"", 2, "a control escape")
    eq(
        str_case("é", spec(5, 9731, 2, 16)),
        "☃☃\"é\"",
        2,
        "multi-byte text and fill",
    )

    var f = FmtBuf()
    f.put_str("é", spec(5, 9731, 3, 16))
    ck_counts(f, 10, 5, 3)
}

fn ck_counts(const f: FmtBuf, bytes: usize, cps: usize, id: i32) {
    if f.len != bytes || f.cp_len != cps {
        println(f"FAIL counters: len {f.len} cp_len {f.cp_len}")
        if CODE == 0 {
            CODE = id
        }
    }
}

fn spill() {
    var f = FmtBuf()
    for var i: usize = 0; i < 120; i += 1 {
        f.text("x".data(), 1, 1)
    }

    f.put_str("hi", spec(200, 0, 2, 16))
    ck_counts(f, 320, 320, 4)
    var s = f.finish()
    var ok = s.size() == 320
        && s[119] == 'x'
        && s[120] == ' '
        && s[315] == ' '
        && s[316] == '"'
        && s[319] == '"'
    if !ok {
        println("FAIL spill content")
        if CODE == 0 {
            CODE = 4
        }
    }
}

fn main() -> i32 {
    bytes()
    quoted()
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
