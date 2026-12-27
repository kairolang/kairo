// `= default` of a variable and of a field is kept in the serialized tree,
// and both dumps print it where it is written

var g_text: string = default
var g_list: [i32]  = default
var g_none: i32

struct Point {
    var    x: i32   = default
    var    y: i32
    static z: [i32] = default
}

fn main() -> i32 {
    const n: i32 = default
    var   m: i32 = 0
    return n + m
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --type-check-only --verify-ast-roundtrip
// RUN: %kairo %s --syntax-only --print-ast=tree > %t.parsed
// RUN: %kairo %s --syntax-only --print-ast=tree --ast-roundtrip > %t.reloaded
// RUN: diff %t.parsed %t.reloaded
// RUN: %FileCheck %s --check-prefix=TREE < %t.reloaded
// RUN: %kairo %s --syntax-only --print-ast=canonical | %FileCheck %s --check-prefix=TEXT
// TREE:      VariableDecl var g_text: string = default
// TREE:      VariableDecl var g_list: [i32] = default
// TREE:      VariableDecl var g_none: i32{{$}}
// TREE:      FieldDecl var x: i32 = default
// TREE-NEXT: FieldDecl var y: i32{{$}}
// TREE-NEXT: FieldDecl static z: [i32] = default
// TREE:      VariableDecl const n: i32 = default
//
// TEXT:      var g_text: string = default
// TEXT-NEXT: var g_list: [i32] = default
// TEXT-NEXT: var g_none: i32{{$}}
// TEXT-NEXT: struct Point { var x: i32 = default; var y: i32; static z: [i32] = default }
// TEXT:      const n: i32 = default; var m: i32 = 0;
