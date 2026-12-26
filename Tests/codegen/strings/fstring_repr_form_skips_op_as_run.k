// `{x:?}` asks for `repr` only: a value whose one string form is an `op as`
// prints under `?` what it would with none, its variant's name, its fields,
// its address or its elements, with a width too. Without `?` it converts.

import std::io::println

enum Plain { M, S }

extend Plain {
    pub fn op as (const self) -> string = "as"
}

struct Fields {
    var n: i32

    pub fn op as (const self) -> string = "as"
}

class Bare {
    pub var n: i32 = 1
    pub fn op as (const self) -> string = "as"
}

enum Payload { None, Some { n: i32 } }

extend Payload {
    pub fn op as (const self) -> string = "as"
}

type Row = [i32]

extend Row {
    pub fn op as (const self) -> string = "row"
}

fn main() -> i32 {
    var p = Plain::S
    println(f"{p}|{p:?}|{p:>10?}")
    var f = Fields { n: 1 }
    println(f"{f}|{f:?}|{f:>15?}")
    println(f"{Bare()}|{Bare():?}")
    println(f"{Payload::Some { n: 1 }}|{Payload::Some { n: 1 }:?}")
    var r: [i32] = [1]
    println(f"{r}|{r:?}|{r:>5?}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      as|Plain::S|  Plain::S
// CHECK-NEXT: as|Fields { n: 1 }|  Fields { n: 1 }
// CHECK-NEXT: as|Bare @ 0x{{[0-9a-f]+}}
// CHECK-NEXT: as|Payload::Some @ 0x{{[0-9a-f]+}}
// CHECK-NEXT: row|[1]|  [1]
