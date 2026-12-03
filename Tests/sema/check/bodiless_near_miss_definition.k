// A bodiless fn with no definition in its file, beside a definition of the
// same name and arity that differs from it only in pointer nullability or
// `const`, is a second overload (functions-overloading.mdx; `*T` and `*T?`
// are distinct types), so a call that picks the declaration type-checks
// and then has nothing to link to. Warned at the declaration, with a note
// at the definition and a fix-it to the definition's parameter types.
// Exact matches, declarations that do have a definition, real overloads,
// an out-of-line method of the same name and `@no_warn` stay quiet.
struct S { var v: i32 }
struct T { var w: i32 }

pub fn release_all(ci: *S, n: i32) -> i32
pub fn release_all(ci: *S?, n: i32) -> i32 { return n }

fn konst(p: *S)
fn konst(p: *const S) { }

fn exact(p: *S)
fn exact(p: *S) { }

fn defined(p: *S)
fn defined(p: *S) { }
fn defined(p: *S?) { }

fn pointee(p: *S)
fn pointee(p: *T?) { }

fn wider(p: *S, n: i32)
fn wider(p: *S?, n: i64) { }

fn moded(@inout x: i32, p: *S)
fn moded(x: i32, p: *S?) { }

fn arity(p: *S)
fn arity(p: *S?, n: i32) { }

@no_warn(SC001W)
fn quiet(p: *S)
fn quiet(p: *S?) { }

module inner {
    fn nested(p: *S)
    fn nested(p: *S?) { }
}

class Box {
    static fn make(p: *S?) -> i32
}
static fn Box::make(p: *S?) -> i32 { return 0 }
fn make(p: *S) -> i32

fn main() -> i32 {
    var s = S { v: 1 }
    return release_all(&s, 0)
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG
// DIAG:      .k:12:8: warning [SC001W]: 'release_all' is declared without a body and defined nowhere in this file; the definition of 'release_all' differs from it only in pointer nullability or 'const', so it is another overload and a call that picks this declaration has nothing to link to
// DIAG-NEXT: fix-it:"{{.*}}":{12:24-12:26}:"*S?"
// DIAG-NEXT: .k:13:8: note [SC001N]: the definition; to declare it, take exactly its parameters
// DIAG:      .k:15:4: warning [SC001W]: 'konst' is declared without a body
// DIAG-NEXT: fix-it:"{{.*}}":{15:13-15:15}:"*const S"
// DIAG-NEXT: .k:16:4: note [SC001N]: the definition
// DIAG-NOT:  'exact'
// DIAG-NOT:  'defined'
// DIAG-NOT:  'pointee'
// DIAG-NOT:  'wider'
// DIAG-NOT:  'moded'
// DIAG-NOT:  'arity'
// DIAG-NOT:  'quiet'
// DIAG:      .k:42:8: warning [SC001W]: 'nested' is declared without a body
// DIAG-NEXT: fix-it:"{{.*}}":{42:18-42:20}:"*S?"
// DIAG-NEXT: .k:43:8: note [SC001N]: the definition
// DIAG-NOT:  'make'
// DIAG-NOT:  SC001
