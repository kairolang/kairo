// Every pack slip in a file is reported in one run, each once, and the
// declarations after a slip parse as written: no S049E or S054E cascade.
// With every fix-it applied the program type-checks, and Sema runs past exact
// repairs, so the slips are the only diagnostics.
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s

struct <...A> Seq {}
struct <T, ...A> First
struct <T, ...A> First<T, Seq<A...>> { type Value = T }
struct <...A> Bad { }
fn <T...> g() {}
fn <...T> h(xs: ...T) {}
fn <..T> k(...xs: T) -> Seq<T..> { return Seq<T...>() }
fn <...T> m(...xs: T) -> Seq<...T> { return Seq<T...>() }
fn <T...> n(xs: T...) {}

// CHECK: pack_spelling_multi.k:11:6: error [S106E]: a pack is declared with '...' before its name: '...T'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_multi.k":{11:5-11:5}:"..."
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_multi.k":{11:6-11:9}:""
// CHECK-NEXT: pack_spelling_multi.k:12:17: error [S106E]: a pack is declared with '...' before its name: '...xs'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_multi.k":{12:13-12:13}:"..."
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_multi.k":{12:17-12:20}:""
// CHECK-NEXT: pack_spelling_multi.k:13:5: error [S108E]: '..' is a range; a pack is declared with '...' before its name: '...T'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_multi.k":{13:5-13:7}:"..."
// CHECK-NEXT: pack_spelling_multi.k:13:30: error [S108E]: '..' is a range; a pack is expanded with '...': 'T...'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_multi.k":{13:30-13:32}:"..."
// CHECK-NEXT: pack_spelling_multi.k:14:30: error [S107E]: a pack is expanded with '...' after it: 'T...'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_multi.k":{14:30-14:33}:""
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_multi.k":{14:34-14:34}:"..."
// CHECK-NEXT: pack_spelling_multi.k:15:6: error [S106E]: a pack is declared with '...' before its name: '...T'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_multi.k":{15:5-15:5}:"..."
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_multi.k":{15:6-15:9}:""
// CHECK-NEXT: pack_spelling_multi.k:15:18: error [S106E]: a pack is declared with '...' before its name: '...xs'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_multi.k":{15:13-15:13}:"..."
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_multi.k":{15:18-15:21}:""
// CHECK-NOT: {{error|warning}}
