// An array extent or a generic value argument that reads a constant each
// branch of a declaration-scope `eval if` on a type fact declares: which `W`
// exists is decided by the late fold, after types are resolved, so the type
// waits for it and is resolved with the surviving `W`. A local, a field, a
// parameter, a `sizeof` operand, a generic type argument, a generic value
// argument (a name and an expression over it), a generic alias whose body
// reads `W`; a second `eval if` reading the layout of a record or an enum
// payload that holds such an array, or the size of such a type directly,
// decided in the round after the first. A constant only one branch declares
// (`KEPT`) is read at once: an out-of-line method whose signature names
// `Buf<KEPT>` matches its declaration.
import std::io

eval if sizeof usize >= 8 {
    eval W = 8
} else {
    eval W = 4
}

eval if sizeof usize >= 4 {
    eval KEPT = 4
}

struct <T> Box {
    var v: T
}

struct <eval N: usize> Buf {
    var a: [u8; N]
}

type <T> Arr = [T; W]

struct Rec {
    var a: [u8; W]
}

enum Pay { Full { a: [u8; W] }, Empty }

eval if sizeof Rec == 8 {
    eval TAG = 1
} else {
    eval TAG = 2
}

eval if sizeof [u8; W] == 8 {
    eval DIRECT = 1
} else {
    eval DIRECT = 2
}

eval if is_trivially_copyable!(Box<[u8; W]>) {
    eval TRIV = 1
} else {
    eval TRIV = 2
}

eval if is_trivially_copyable!(Pay) {
    eval PAY = 1
} else {
    eval PAY = 2
}

class Keep {
    pub var x: i32
    pub fn f(self, p: *Buf<KEPT>) -> usize
}

fn Keep::f(self, p: *Buf<KEPT>) -> usize {
    return sizeof Buf<KEPT>
}

fn width(p: *[u8; W]) -> usize {
    return sizeof [u8; W]
}

fn main() -> i32 {
    var b: [u8; W]
    var r: Rec
    var x: Box<[u8; W]>
    var y: Buf<W>
    var y2: Buf<W * 2>
    var z: [u8; W * 2]
    var al: Arr<u8>
    var k: Keep
    var kb: Buf<KEPT>
    io::println(f"local {sizeof [u8; W]} {sizeof usize}")
    io::println(f"field {sizeof Rec}")
    io::println(f"param {width(&b)}")
    io::println(f"args {sizeof Box<[u8; W]>} {sizeof Buf<W>}")
    io::println(f"expr {sizeof Buf<W * 2> == sizeof [u8; W] * 2} {sizeof [u8; W * 2] == sizeof [u8; W] * 2}")
    io::println(f"alias {sizeof Arr<u8>}")
    io::println(f"chain {sizeof Rec == 8} {TAG}")
    io::println(f"facts {DIRECT == TAG} {TRIV} {PAY}")
    io::println(f"kept {k.f(&kb)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT
// OUT: local [[N:[0-9]+]] [[N]]
// OUT-NEXT: field [[N]]
// OUT-NEXT: param [[N]]
// OUT-NEXT: args [[N]] [[N]]
// OUT-NEXT: expr true true
// OUT-NEXT: alias [[N]]
// OUT-NEXT: chain {{true 1|false 2}}
// OUT-NEXT: facts true 1 1
// OUT-NEXT: kept 4
