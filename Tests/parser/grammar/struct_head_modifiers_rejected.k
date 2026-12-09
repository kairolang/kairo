// A struct has no base and nothing derives from it, so `derives`, `virtual`,
// `override` and `final` on a struct or a union are each their own error.
// The bases after `derives` are still parsed, so the body after them parses
// with no cascade, and the modifiers come with a fix-it that removes them.

struct Base { var x: i32 }

struct Derived derives Base { var y: i32 }

union Overlay derives Base { var a: i32; var b: f32 }

final struct Sealed { var x: i32 }

virtual struct Dispatch { var x: i32 }

override union Over { var a: i32 }

// a class keeps all of them
class Root { pub var x: i32 = 0 }
final class Leaf derives Root { }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --syntax-only 2>&1 1>/dev/null || true; } | %FileCheck %s
// CHECK: struct_head_modifiers_rejected.k:8:24: error [S111E]: a struct cannot derive from another type; a struct is its fields
// CHECK-NEXT: note [S111N]: declare a 'class' to inherit, or name an interface with 'impl'
// CHECK: struct_head_modifiers_rejected.k:10:23: error [S111E]: a union cannot derive from another type
// CHECK: struct_head_modifiers_rejected.k:12:1: error [S113E]: a struct cannot be 'final': nothing derives from a struct
// CHECK-NEXT: fix-it:"{{.*}}struct_head_modifiers_rejected.k":{12:1-12:6}:""
// CHECK: struct_head_modifiers_rejected.k:14:1: error [S112E]: a struct cannot be 'virtual': a struct has no virtual methods
// CHECK-NEXT: fix-it:"{{.*}}struct_head_modifiers_rejected.k":{14:1-14:8}:""
// CHECK: struct_head_modifiers_rejected.k:16:1: error [S112E]: a union cannot be 'override'
// CHECK-NEXT: fix-it:"{{.*}}struct_head_modifiers_rejected.k":{16:1-16:9}:""
// CHECK-NOT: error [
