// The primitives that take their text from a wider or a software type: the
// 256- and 512-bit integers and floats, the 8-bit floats, byte, and C's wide
// character types. Each gives one text three ways: `as string`, in an
// f-string and through a `ToString` bound.

import std::{
    c_char16,
    c_char8,
    c_wchar,
}
import std::io

var failed: i32 = 0

fn <T impl ToString> check(const what:    string,
                           const v:       T,
                           const direct:  string,
                           const fstring: string,
                           const want:    string) {
    var bound = v as string
    if direct != want || fstring != want || bound != want {
        failed += 1
        io::println(
            f"{what}: as '{direct}', f-string '{fstring}', bound '{bound}', want '{want}'",
        )
    }
}

fn t_ints() {
    var a = i256::MIN
    check(
        "i256 min",
        a,
        a as string,
        f"{a}",
        "-57896044618658097711785492504343953926634992332820282019728792003956564819968",
    )

    var b = u256::MAX
    check(
        "u256 max",
        b,
        b as string,
        f"{b}",
        "115792089237316195423570985008687907853269984665640564039457584007913129639935",
    )

    var c = i512::MIN
    check(
        "i512 min",
        c,
        c as string,
        f"{c}",
        "-6703903964971298549787012499102923063739682910296196688861780721860882015036773488400937149083451713845015929093243025426876941405973284973216824503042048",
    )

    var d = u512::MAX
    check(
        "u512 max",
        d,
        d as string,
        f"{d}",
        "13407807929942597099574024998205846127479365820592393377723561443721764030073546976801874298166903427690031858186486050853753882811946569946433649006084095",
    )
}

fn t_floats() {
    var a = 1.5 as f256
    check("f256", a, a as string, f"{a}", "1.5")
    var b = f256::NEG_INFINITY
    check("f256 -inf", b, b as string, f"{b}", "-inf")
    var c = f256::NAN
    check("f256 nan", c, c as string, f"{c}", "nan")
    var d = -0.0 as f512
    check("f512 -0", d, d as string, f"{d}", "-0")
    var e = 0.25 as f512
    check("f512", e, e as string, f"{e}", "0.25")
    var g = 1.5 as f8e4m3
    check("f8e4m3", g, g as string, f"{g}", "1.5")
    var h = f8e4m3::NAN
    check("f8e4m3 nan", h, h as string, f"{h}", "nan")
    var i = -1.5 as f8e5m2
    check("f8e5m2", i, i as string, f"{i}", "-1.5")
    var j = f8e5m2::INFINITY
    check("f8e5m2 inf", j, j as string, f"{j}", "inf")
}

fn t_others() {
    var a = 0 as byte
    check("byte 0", a, a as string, f"{a}", "00")
    var b = 255 as byte
    check("byte 255", b, b as string, f"{b}", "ff")
    var c = 255 as c_char8
    check("c_char8", c, c as string, f"{c}", "255")
    var d = 65535 as c_char16
    check("c_char16", d, d as string, f"{d}", "65535")
    var e = 65 as c_wchar
    check("c_wchar", e, e as string, f"{e}", "65")
}

fn main() -> i32 {
    t_ints()
    t_floats()
    t_others()
    io::println(f"wide prim text: {failed} failed, done")
    return 0
}

// CHECK-NOT: want
// CHECK: wide prim text: 0 failed, done

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
