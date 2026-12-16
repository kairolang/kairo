// `line!`, `file!`, a crash message and a panic site carry the place the
// `@line` and `@file` above them report, in a function body and in a class
// body. A directive written in a comment or a string is text, a body may end
// in one, and --remap-path-prefix applies to a `@file` path.
import std::io::println

class Bad {
    var code: i32
}

class Box {
    var v: i32 = 0

    /// A documented method.
    @file("gen/box.in")
    @line(500)
    pub fn where_am_i(self) -> i32 {
        return line!()
    }

    @file("gen/tail.in")
}

@line(10)
fn risky(n: i32) panic(Bad) -> i32 {
    if n > 0 {
        @file("gen/deep.in")
        @line(900)
        panic Bad { code: n }
    }

    return n
    @line(14)
}

/*
@line(1)
*/
fn main() -> i32 {
    @file("gen/main.in") // a comment may follow
    @line(0x64)
    println(f"{file!()}:{line!()}")
    println(f"{Box().where_am_i()}")
    var s = "
@line(7)
"
    println(f"{line!()} {s.size()}")
    try {
        risky(1)
    } catch e: Bad {
        println(f"caught {e.code}")
    }

    var p: *i32? = &null
    return *unwrap!(p)
    @line(1)
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s -o %t.d/a.exe --remap-path-prefix=gen=input
// RUN: { %t.d/a.exe 2>&1 || true; } | %FileCheck %s --check-prefix=OUT
// RUN: { %kairo %s --print-ir 2>/dev/null || true; } | %FileCheck %s --check-prefix=SITE
// OUT: input/main.in:100
// OUT-NEXT: 501
// OUT-NEXT: 105 10
// OUT-NEXT: caught 1
// OUT-NEXT: unwrap!(p) on null at input/main.in:113:13
// SITE: {{[0-9]+}}u, 900u, 9u, "gen/deep.in"
