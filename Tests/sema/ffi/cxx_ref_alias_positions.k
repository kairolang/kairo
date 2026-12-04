ffi "c++" import "cxx_ref_alias.h"

fn by_alias(r: IntRef) -> i32 { return r }
fn by_const_alias(r: CIntRef) -> i32 { return r }
fn by_rvalue_alias(r: IntRRef) -> i32 { return r }
fn kairo_ret(@inout a: i32) -> IntRef { return a }
class Holder { pub var f: IntRef }
type Alias = IntRef
fn use_alias(a: Alias) { }
fn in_vector(v: [IntRef]) { }
fn in_nullable(p: *IntRef?) { }
type <T> KR = Ref<T>
fn by_generic_alias(x: KR<i32>) -> i32 { return x }

fn Gadget::get(self) -> IntRef { return self.v }

fn main() -> i32 {
    var n: i32 = 1
    var local: IntRef = n
    bump(&n)
    var *p = &n
    return n + (*p)
}

// --- lit wiring -----------------------------------------------------------
// A C++ alias of a reference (`using IntRef = int&;`) stands where
// `ffi::ref<i32>` may and nowhere else: a parameter, a local, a field, a
// Kairo function's return, a Kairo alias, a generic argument and the inside
// of another type are one SC293E each, and the use of the Kairo alias is
// not judged again. A parameter's fix-it gives it the mode that binds the
// same argument: '@inout' for int&, none for const int&, '@move' for int&&.
// A generic Kairo alias over the dependent `Ref<T>` names a reference only
// once instantiated, so its use is the one judged. The out-of-line definition of the C++ `IntRef
// Gadget::get()` returns it, and a call of the C++ `bump(IntRef)` passes
// `&n`: neither is an error.
//
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not=error
// DIAG-DAG: cxx_ref_alias_positions.k:3:16: error [SC293E]: 'IntRef' names a C++ reference, and nothing in Kairo can hold a reference
// DIAG-DAG: fix-it:"{{.*}}cxx_ref_alias_positions.k":{3:13-3:{{[0-9]+}}}:"@inout "
// DIAG-DAG: fix-it:"{{.*}}cxx_ref_alias_positions.k":{3:16-3:{{[0-9]+}}}:"i32"
// DIAG-DAG: cxx_ref_alias.h:3:{{[0-9]+}}: note [SC293N]: 'IntRef' is declared as a reference here
// DIAG-DAG: cxx_ref_alias_positions.k:4:22: error [SC293E]: 'CIntRef' names a C++ reference
// DIAG-DAG: fix-it:"{{.*}}cxx_ref_alias_positions.k":{4:22-4:{{[0-9]+}}}:"i32"
// DIAG-DAG: cxx_ref_alias_positions.k:5:23: error [SC293E]: 'IntRRef' names a C++ reference
// DIAG-DAG: fix-it:"{{.*}}cxx_ref_alias_positions.k":{5:20-5:{{[0-9]+}}}:"@move "
// DIAG-DAG: fix-it:"{{.*}}cxx_ref_alias_positions.k":{5:23-5:{{[0-9]+}}}:"i32"
// DIAG-DAG: cxx_ref_alias_positions.k:6:32: error [SC293E]: 'kairo_ret' cannot return 'IntRef' (a C++ reference): it is declared in Kairo, not C++
// DIAG-DAG: cxx_ref_alias_positions.k:7:27: error [SC293E]: 'IntRef' names a C++ reference
// DIAG-DAG: cxx_ref_alias_positions.k:8:14: error [SC293E]: 'IntRef' names a C++ reference
// DIAG-DAG: cxx_ref_alias_positions.k:10:18: error [SC293E]: 'IntRef' names a C++ reference
// DIAG-DAG: cxx_ref_alias_positions.k:11:20: error [SC293E]: 'IntRef' names a C++ reference
// DIAG-DAG: cxx_ref_alias_positions.k:13:24: error [SC293E]: 'KR<i32>' names a C++ reference
// DIAG-DAG: fix-it:"{{.*}}cxx_ref_alias_positions.k":{13:21-13:{{[0-9]+}}}:"@inout "
// DIAG-DAG: fix-it:"{{.*}}cxx_ref_alias_positions.k":{13:24-13:{{[0-9]+}}}:"i32"
// DIAG-DAG: cxx_ref_alias_positions.k:19:16: error [SC293E]: 'IntRef' names a C++ reference
