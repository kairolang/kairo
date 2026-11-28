// An `op as` to one target declared in the type's body and in an extension
// is an error at the use, explicit or implicit, naming both: a member is not
// replaced by an extension. Two extensions in different files are covered in
// ext_op_as_ambiguous_files/; two blocks of one file that repeat the
// conversion are a redeclaration (extension_member_twice.k).

struct M { var v: i32 }

struct Feet {
    var v: i32
    @implicit fn op as (const self) -> M { return M{v: self.v} }
}

extend Feet {
    @implicit fn op as (const self) -> M { return M{v: self.v * 2} }
}

fn take(m: M) -> i32 { return m.v }

fn main() -> i32 {
    var f = Feet{v: 1}
    var a = take(f)
    var b = f as M
    return a + b.v
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: ext_op_as_ambiguous.k:22:18: error [SC340E]: the conversion from 'Feet' to 'M' is ambiguous: the type's body and an extension both declare it
// CHECK-NEXT: ext_op_as_ambiguous.k:11:15: note [SC340N]: one 'op as' is declared here
// CHECK-NEXT: ext_op_as_ambiguous.k:15:15: note [SC340N]: another is declared here
// CHECK: ext_op_as_ambiguous.k:23:13: error [SC340E]: the conversion from 'Feet' to 'M' is ambiguous: the type's body and an extension both declare it
