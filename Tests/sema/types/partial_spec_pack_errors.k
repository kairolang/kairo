// The pack shapes a partial specialization's pattern cannot take, each one
// error at the declaration and none hiding the next:
//   a pack named without `...` (`Bare<A, Rest>`): SC203E, and never a
//     second primary (R029E, "redefinition");
//   an expansion that does not end its argument list: the pack cannot be
//     bound from it (SC116E);
//   a type pack that is not the partial's last generic parameter (SC116E).
// A pattern that is exactly the type's own parameters, the pack expanded,
// is the primary form: with no `requires` clause it is a redefinition, as
// `<T> Box<T>` beside `Box` is.
class <T> Box {
    var v: T
}

struct <...T> Tup { }

struct <A, ...Rest> Bare { }
struct <A, ...Rest> Bare<*A, Rest> { }
struct <A, ...Rest> Bare<A, Rest> { }

struct <R, ...Args> Mid { }
struct <T, ...Args> Mid<*T, Args..., Args...> { }
struct <T, ...Args> Mid<Tup<Args..., T>> { }

struct <R, S> Lead { }
struct <...Args, T> Lead<Tup<Args...>, T> { }

struct <T, ...R> Same { }
struct <T, ...R> Same<T, R...> { }

fn main() -> i32 {
    var later: Missing = 1
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: partial_spec_pack_errors.k:18:30: error [SC203E]: 'Rest' is a type pack and stands for several types; a specialization's pattern argument cannot have it as its type
// CHECK: partial_spec_pack_errors.k:19:29: error [SC203E]: 'Rest' is a type pack and stands for several types; a specialization's pattern argument cannot have it as its type
// CHECK: partial_spec_pack_errors.k:22:29: error [SC116E]: a partial specialization whose pattern expands its pack before the end of an argument list is not yet supported
// CHECK-NEXT: partial_spec_pack_errors.k:22:1: note [SC116N]: this partial specialization is never selected; end the argument list with the pack
// CHECK: partial_spec_pack_errors.k:23:29: error [SC116E]: a partial specialization whose pattern expands its pack before the end of an argument list is not yet supported
// CHECK: partial_spec_pack_errors.k:26:{{[0-9]+}}: error [SC116E]: a partial specialization whose type pack is not its last generic parameter is not yet supported
// CHECK-NEXT: partial_spec_pack_errors.k:26:1: note [SC116N]: this partial specialization is never selected; declare the pack last
// CHECK: partial_spec_pack_errors.k:29:1: error [R029E]: redefinition of 'Same'
// CHECK-NEXT: partial_spec_pack_errors.k:28:1: note [R029N]: previous definition of 'Same' is here
// CHECK: partial_spec_pack_errors.k:32:16: error [R021E]: unknown type name 'Missing'
