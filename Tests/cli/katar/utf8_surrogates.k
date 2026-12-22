// ktcompress names go through to_utf8. Where wchar_t is 16 bits a name outside
// the BMP arrives as a surrogate pair, which is one code point and four UTF-8
// bytes; writing each half as three bytes gives CESU-8, which no UTF-8 reader
// accepts. The pair is built here from its two halves so the case runs on a
// host whose wchar_t is 32 bits too.

ffi "c++" import "string"

import UTF8::*
import std::c_wchar
import std::io

fn show(label: string, ws: *(cxx::std::wstring)) {
    var s            = to_utf8(ws)
    var line: string = ""
    var i:    usize  = 0
    while i < s.size() {
        line += f"{s.data()[i]} "
        i += 1
    }

    io::println(f"{label}: {line}")
}

fn units(a: u32, b: u32, n: i32) -> cxx::std::wstring {
    var ws: cxx::std::wstring
    ws.push_back(a as c_wchar)
    if n > 1 {
        ws.push_back(b as c_wchar)
    }

    return ws
}

fn main() -> i32 {
    var pair = units(0xD83D, 0xDE00, 2)
    show("pair", &pair)

    // The code point itself, as a 32-bit wchar_t holds it: the same bytes.
    var whole = units(0x1F600, 0, 1)
    show("whole", &whole)

    var ascii = units(0x61, 0xE9, 2)
    show("latin", &ascii)

    var euro = units(0x20AC, 0, 1)
    show("euro", &euro)

    var lone_high = units(0xD83D, 0x61, 2)
    show("high_then_bmp", &lone_high)

    var lone_low = units(0xDE00, 0x61, 2)
    show("low_first", &lone_low)

    var tail_high = units(0x61, 0xD83D, 2)
    show("high_at_end", &tail_high)

    var two_highs = units(0xD83D, 0xD83D, 2)
    show("two_highs", &two_highs)

    var edge = units(0xD800, 0xDC00, 2)
    show("first_pair", &edge)

    var last = units(0xDBFF, 0xDFFF, 2)
    show("last_pair", &last)

    return 0
}

// --- lit wiring ---------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -I %S/../../../Extras/KaTAR -o %t.exe
// A 16-bit wchar_t cannot hold "whole"'s single unit: it keeps the low half, U+F600.
// RUN: %t.exe | %FileCheck %s -DWHOLE="%if host-windows %{239 152 128%} %else %{240 159 152 128%}"
// CHECK: pair: 240 159 152 128
// CHECK-NEXT: whole: [[WHOLE]]
// CHECK-NEXT: latin: 97 195 169
// CHECK-NEXT: euro: 226 130 172
// CHECK-NEXT: high_then_bmp: 237 160 189 97
// CHECK-NEXT: low_first: 237 184 128 97
// CHECK-NEXT: high_at_end: 97 237 160 189
// CHECK-NEXT: two_highs: 237 160 189 237 160 189
// CHECK-NEXT: first_pair: 240 144 128 128
// CHECK-NEXT: last_pair: 244 143 191 191
