// An ambiguous import (R016E: two user modules' `BigInt`, imported together)
// is CONTAINED: it poisons the uses of that one name and nothing else. It
// does not hard-stop the importing TU after I (which would leave no signature in it
// resolved and fail every caller of an unrelated generic method:
// "could not deduce every generic parameter" / "parameter type is
// unresolved", as in one BigInt clash with many SC063E on
// `ctx->alloc<Node>()`). Two wildcard imports alone are no error: the clash
// is reported where the name is used, with a note per candidate, and the
// use is poisoned without a cascade.

// RUN: cd %S/inputs/ambiguous_contained && { %kairo %s -I . --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["

// CHECK: ambiguous_contained.k:29:12: error [R016E]: ambiguous import: 'BigInt' names more than one non-function symbol
// CHECK-DAG: A.k:2:5: note [R016N]: 'BigInt' could be the class declared here
// CHECK-DAG: B.k:3:5: note [R016N]: 'BigInt' could be the class declared here
//

import M::Ctx::*;
import M::A::*; import M::B::*;

fn g(ctx: unsafe *Ctx) -> i32 {
    var a: unsafe *i32 = ctx->alloc<i32>();
    var c: unsafe *i32 = ctx->alloc_array<i32>(1);
    return ctx->h(1) + free_alloc<i32>(2);
}

// A use of the ambiguous name: R016E here, and no cascade.
fn use_it() -> i32 {
    var b: BigInt;
    return 0;
}
