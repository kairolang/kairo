// A type of its own that conforms to FromString parses through
// `parse<T>()`, `try_parse<T>()` and a bound on the interface, with the type
// argument written and inferred. The primitives answer to the same names, and
// a failing parse raises the ParseError.

import std::io

static fails: i32 = 0

fn ck(ok: bool, what: string) {
    if !ok {
        io::println(f"FAIL {what}")
        fails += 1
    }
}

struct Celsius {
    var deg: i32
}

extend Celsius impl FromString {
    static fn from_string(const s: string) -> Celsius? {
        var v? = i32::from_string(s)
        if !v? {
            return null
        }

        return Celsius { deg: v }
    }

    static fn try_from_string(const s: string) panic(ParseError) -> Celsius = Celsius {
        deg: i32::try_from_string(s),
    }
}

fn <T impl FromString> read(const s: string) -> T? = T::from_string(s)

fn <T impl FromString> fill(const s: string, @inout out: T) -> bool {
    var v? = T::from_string(s)
    if !v? {
        return false
    }

    out = v
    return true
}

fn main() -> i32 {
    var a? = "20".parse<Celsius>()
    ck(a? && a.deg == 20, "parse<Celsius>")
    var b = try "-4".try_parse<Celsius>() catch e: ParseError => Celsius { deg: 0 }
    ck(b.deg == -4, "try_parse<Celsius>")

    var c? = read<Celsius>("7")
    ck(c? && c.deg == 7, "read<Celsius>")
    var d = Celsius { deg: 0 }
    ck(fill("8", &d) && d.deg == 8, "fill, T inferred")
    var n: i32 = 0
    ck(fill("9", &n) && n == 9, "fill, T inferred as i32")

    var e? = i32::from_string("12")
    ck(e? && e == 12, "i32::from_string")
    var f? = f64::from_string("1.5")
    ck(f? && f == 1.5, "f64::from_string")

    var reason = ""
    try {
        var g = "warm".try_parse<Celsius>()
    } catch err: ParseError {
        reason = f"{err.kind as u8}@{err.at}"
    }

    ck(reason == f"{ParseErrorKind::InvalidChar as u8}@0", f"try_parse<Celsius> error: {reason}")

    if fails == 0 {
        io::println("OK")
    }

    return fails
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: OK
