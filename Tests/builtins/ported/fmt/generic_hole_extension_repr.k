// In a generic function, an f-string hole is formatted per instance with the
// same rules as a concrete value: a value whose `repr()` or `op as` is declared
// in an `extend` block prints its conversion, as it does in a concrete hole
// (language/generics.mdx, f-strings in a generic body). A type with `repr()` in a
// class body, or `op as` in a struct body, formats the same way through the
// same generic function.
// The three `show` calls below are the smallest cases.

import std::io::*

var CODE: i32 = 0

fn ck(const got: string, const want: string, id: i32, const name: string) {
    if !(got == want) {
        println(f"FAIL {name}: got [{got}] want [{want}]")
        if CODE == 0 {
            CODE = id
        }
    }
}

struct ExtRepr {
    var n: i32
}

extend ExtRepr {
    pub fn repr(const self) -> string { return f"ER{self.n}" }
}

struct ExtAs {
    var n: i32
}

extend ExtAs {
    pub fn op as(const self) -> string { return f"EA{self.n}" }
}

struct BodyAsExtRepr {
    var n: i32
    fn op as(self) -> string { return "opas" }
}

extend BodyAsExtRepr {
    pub fn repr(const self) -> string { return "repr" }
}

fn <T> show(x: T) -> string {
    return f"{x}"
}

fn main() -> i32 {
    var b = ExtRepr { n: 2 }
    var c = ExtAs { n: 3 }
    var d = BodyAsExtRepr { n: 1 }
    ck(f"{b}", "ER2", 1, "concrete extension repr")
    ck(f"{c}", "EA3", 1, "concrete extension op as")
    ck(f"{d}", "repr", 1, "concrete: repr is preferred to op as")
    ck(show(b), "ER2", 2, "generic extension repr")
    ck(show(c), "EA3", 3, "generic extension op as")
    ck(show(d), "repr", 4, "generic: repr is preferred to op as")
    if CODE == 0 {
        println("ok")
    }

    return CODE
}

// --- lit wiring ---
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK-NOT: FAIL
// CHECK: ok
