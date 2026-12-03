// A whole local moved into an initializer field, a struct literal's field
// or an enum variant's payload field, is an initialization of that field:
// a destructive move (moves.mdx, Which moves are destructive). The
// moved-from local is not destroyed again, so a destructor that counts
// itself runs once per value. A move on one path only takes the drop flag.
// A COPY local copied into a field keeps both objects.

import std::io::println

var finals: i32 = 0
var copies: i32 = 0

class Tok {
    var n: i32 = 0
    fn Tok(self) { }
    fn Tok(self, n: i32) { self.n = n }
    @move fn Tok(self, other: Self) = default
    fn op finally(self) { finals += 1 }
}

class Cp {
    var n: i32 = 0
    fn Cp(self) { }
    fn Cp(self, n: i32) { self.n = n }
    @copy fn Cp(self, other: Self) { self.n = other.n }
    fn op finally(self) { copies += 1 }
}

struct S { var t: Tok }
struct P { var a: Tok; var b: Tok }
struct C { var c: Cp }

enum Held { Empty, Owned { t: Tok } }

fn struct_init() {
    var tok = Tok(8)
    var s = S { t: tok }
}

fn struct_two() {
    var x = Tok(1)
    var y = Tok(2)
    var p = P { b: y, a: x }
}

fn variant_init() {
    var tok = Tok(8)
    var h = Held::Owned { t: tok }
}

fn take(s: S) { }

fn struct_arg() {
    var tok = Tok(3)
    take(S { t: tok })
}

fn on_one_path(c: bool) {
    var tok = Tok(4)
    if c {
        var s = S { t: tok }
    }
}

fn copy_init() {
    var c = Cp(5)
    var s = C { c: c }
    println(f"copy {c.n} {s.c.n}")
}

fn run(const name: string, want: i32) -> i32 {
    var got = finals
    finals = 0
    if got != want {
        println(f"FAIL {name}: {got} destructor calls, want {want}")
        return 1
    }
    return 0
}

fn main() -> i32 {
    var fails = 0
    struct_init()
    fails += run("struct literal", 1)
    struct_two()
    fails += run("struct literal, two fields", 2)
    variant_init()
    fails += run("variant", 1)
    struct_arg()
    fails += run("struct literal argument", 1)
    on_one_path(true)
    fails += run("one path, taken", 1)
    on_one_path(false)
    fails += run("one path, not taken", 1)
    copy_init()
    if copies != 2 {
        println(f"FAIL copy: {copies} destructor calls, want 2")
        fails += 1
    }
    println(f"fails {fails}")
    return fails
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d %t.o2.d
// RUN: rm -f %t.exe %t.o2.exe %t.out %t.o2.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.o2.d
// RUN: %t.o2.exe > %t.o2.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.o2.out
// OUT-NOT: FAIL
// OUT: copy 5 5
// OUT-NOT: FAIL
// OUT: fails 0
