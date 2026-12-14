// A NaN prints as "nan" whatever its sign bit: one source, one output on every target.
// Rules asserted: Lib/builtin/base/text_float.k f64_to_text ("every NaN `nan` whatever its sign
// and payload"); the fmt holes print the same text for a spec-less hole, a precision, `e` / `E`
// and a width. Infinities and zero keep their sign.

import std::io::*

var CODE: i32 = 0

fn ck(const got: string, const want: string, id: i32) {
    if !(got == want) {
        println(f"FAIL {id}: got [{got}] want [{want}]")
        if CODE == 0 {
            CODE = id
        }
    }
}

fn main() -> i32 {
    var n64 = __builtin_bitcast<f64, u64>(0xFFF8000000000000)
    var n32 = __builtin_bitcast<f32, u32>(0xFFC00000)
    var p64 = __builtin_bitcast<f64, u64>(0x7FF8000000000000)
    var q64 = __builtin_bitcast<f64, u64>(0xFFF0000000000123)
    ck(f"{n64}", "nan", 1)
    ck(f"{n64:.3}", "nan", 2)
    ck(f"{n64:e}", "nan", 3)
    ck(f"{n64:E}", "NAN", 4)
    ck(f"{n64:8}", "     nan", 5)
    ck(f"{n64:<8}", "nan     ", 6)
    ck(f"{q64}", "nan", 7)
    ck(f"{p64}", "nan", 8)
    ck(f"{n32}", "nan", 9)
    ck(f"{n32:.3}", "nan", 10)
    ck(f"{n32:e}", "nan", 11)
    ck(f"{n32:8}", "     nan", 12)
    var inf: f64 = f64::INFINITY
    var nz: f64 = -0.0
    ck(f"{-inf}", "-inf", 15)
    ck(f"{nz}", "-0", 16)
    println(f"done {CODE}")
    return CODE
}

// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: done 0
