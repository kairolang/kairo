// In an expression `..` is the range operator, an open range included, so
// `xs..` as a call argument stays a range: no pack slip (S108E) is read into
// it, and the call is judged as passing a range.
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s

fn <...T> g(...xs: T) {}
fn <...T> f(...xs: T) { g(xs..) }

// CHECK-NOT: S108E
// CHECK: pack_spelling_open_range.k:7:27: error [SC207E]
// CHECK: pack_spelling_open_range.k:7:27: error [SC085E]
// CHECK-NOT: S108E
