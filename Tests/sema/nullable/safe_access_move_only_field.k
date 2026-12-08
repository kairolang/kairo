// `x?.m` reads as `if x? => x.m else null`, so its value is the field taken
// out of `x`, and a field cannot be moved into an `if` arm's value. A field
// whose type cannot be copied is SC182E, with the `.copy()` fix-it where the
// type copies itself; a nullable field (`m: T?`) is checked by its payload.
// A chain that ends in a method only reads the field as its receiver, and a
// field that copies is copied: both compile.

class P {
    pub var name:  string  = "n"
    pub var alias: string? = "a"
    pub var id:    i32     = 1
    fn P(self) { }
    fn label(self) -> string { return "l" }
}

fn coalesced(p: P?) -> usize {
    var v = p?.name ?? ""; return v.size()
}

fn bound(p: P?) -> i32 {
    var q? = p?.name
    return 0
}

fn nullable_field(p: P?) -> usize {
    var v = p?.alias ?? ""; return v.size()
}

fn through(p: *P?) -> usize {
    var v = p?->name ?? ""; return v.size()
}

fn copied(p: P?) -> usize {
    return (p?.name.copy() ?? "").size()
}

fn receiver(p: P?) -> usize {
    return p?.name.size() ?? 0
}

fn called(p: P?) -> usize {
    return (p?.label() ?? "").size()
}

fn copyable(p: P?) -> i32 {
    return p?.id ?? 0
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK:      safe_access_move_only_field.k:17:13: error [SC182E]: cannot copy a value of type 'string': 'p?.name' copies the field out when the value is not null, and that value cannot be copied
// CHECK-NEXT: safe_access_move_only_field.k:17:13: note [I900N]: '?.' reads as an 'if' expression whose arm is the field, and a field cannot be moved into its value
// CHECK-NEXT: safe_access_move_only_field.k:17:20: note [I900N]: 'string' has a 'copy' method: write 'p?.name.copy()' to copy the value
// CHECK-NEXT: fix-it:"{{.*}}":{17:20-17:20}:".copy()"
// CHECK:      safe_access_move_only_field.k:21:14: error [SC182E]: cannot copy a value of type 'string': 'p?.name' copies the field out
// CHECK:      fix-it:"{{.*}}":{21:21-21:21}:".copy()"
// CHECK:      safe_access_move_only_field.k:26:13: error [SC182E]: cannot copy a value of type 'string': 'p?.alias' copies the field out
// CHECK:      fix-it:"{{.*}}":{26:21-26:21}:".copy()"
// CHECK:      safe_access_move_only_field.k:30:13: error [SC182E]: cannot copy a value of type 'string': 'p?->name' copies the field out
// CHECK:      fix-it:"{{.*}}":{30:21-30:21}:".copy()"
