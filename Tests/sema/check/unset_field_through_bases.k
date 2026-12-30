// A field a base leaves unset is no less unset one class further down: a
// global of such a class has nothing to build it, at any distance from the
// class that declares the field. A local may set the field before it is read

class Base { pub var ok: bool }
class Part derives Base { pub var n: i32 = 1 }
class Leaf derives Part { pub var m: i32 = 2 }

var direct: Base
// CHECK: unset_field_through_bases.k:[[@LINE-1]]:{{[0-9]+}}: error [SC179E]: 'direct' is declared without an initializer
var part: Part
// CHECK: unset_field_through_bases.k:[[@LINE-1]]:{{[0-9]+}}: error [SC179E]: 'part' is declared without an initializer, and 'Part' has no default constructor: the implicit one cannot build its base ('Base' has no default constructor
var leaf: Leaf
// CHECK: unset_field_through_bases.k:[[@LINE-1]]:{{[0-9]+}}: error [SC179E]: 'leaf' is declared without an initializer, and 'Leaf' has no default constructor: the implicit one cannot build its base ('Part' has no default constructor

class Sound { pub var ok: bool = true }
class Kid derives Sound { pub var n: i32 = 1 }
var kid: Kid

fn local() -> bool {
    var p: Part
    p.ok = true
    return p.ok
}

fn main() -> i32 { return if local() && kid.ok => 0 else => 1 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
