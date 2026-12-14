// Which types are zero-sized, read through `sizeof` and `alignof` as eval
// constants: void, a record with no fields, one whose fields are all
// zero-sized (constructors, a destructor and methods included), [T; 0]
// (aligned like T), [Z; N], a union of zero-sized members and an empty
// union. A pointer is not. An eval condition folds only these layouts; the
// enum, generic-instance and virtual-class rows are run tests
// (codegen/zst/adt_run.k, generic_run.k, fields_run.k).
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --allow-empty --implicit-check-not=error

struct Marker {}
struct Two { var a: Marker; var b: Marker }
class Life {
    var m: Marker
    fn Life(self) { }
    fn op finally(self) { }
    fn get(self) -> i32 { return 1 }
}
union UE { var a: Marker; var b: Two }
union Empty {}
union UA { var m: Marker; var z: [u64; 0] }

fn main() -> i32 {
    eval if sizeof void != 0 || alignof void != 1 { compile_error!("void") }
    eval if sizeof Marker != 0 || alignof Marker != 1 { compile_error!("Marker") }
    eval if sizeof Two != 0 || sizeof Life != 0 { compile_error!("records") }
    eval if sizeof [u64; 0] != 0 || alignof [u64; 0] != alignof u64 { compile_error!("[T; 0]") }
    eval if sizeof [Marker; 5] != 0 || sizeof [[Marker; 3]; 4] != 0 { compile_error!("[Z; N]") }
    eval if sizeof UE != 0 || sizeof Empty != 0 { compile_error!("unions") }
    eval if sizeof UA != 0 || alignof UA != 8 { compile_error!("UA") }
    eval if sizeof *Marker != sizeof usize { compile_error!("pointer") }
    return 0
}
