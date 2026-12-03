// Every pack slip in a file is reported in one run, each once, and the
// declarations after a slip parse as written: no S049E or S054E cascade.
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s

struct <...A> seq
struct <T, ...A> first
struct <T, ...A> first<T, seq<A...>> { type value = T }
struct <...A> bad<A> { }
fn <T...> g() {}
fn <...T> h(xs: ...T) {}
fn <..T> k(...xs: T) -> seq<T..> {}
fn <...T> m(...xs: T) -> seq<...T> {}
fn <T...> n(xs: T...) {}

// CHECK: pack_spelling_multi.k:9:6: error [S106E]: a pack is declared with '...' before its name: '...T'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_multi.k":{9:5-9:5}:"..."
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_multi.k":{9:6-9:9}:""
// CHECK-NEXT: pack_spelling_multi.k:10:17: error [S106E]: a pack is declared with '...' before its name: '...xs'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_multi.k":{10:13-10:13}:"..."
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_multi.k":{10:17-10:20}:""
// CHECK-NEXT: pack_spelling_multi.k:11:5: error [S108E]: '..' is a range; a pack is declared with '...' before its name: '...T'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_multi.k":{11:5-11:7}:"..."
// CHECK-NEXT: pack_spelling_multi.k:11:30: error [S108E]: '..' is a range; a pack is expanded with '...': 'T...'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_multi.k":{11:30-11:32}:"..."
// CHECK-NEXT: pack_spelling_multi.k:12:30: error [S107E]: a pack is expanded with '...' after it: 'T...'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_multi.k":{12:30-12:33}:""
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_multi.k":{12:34-12:34}:"..."
// CHECK-NEXT: pack_spelling_multi.k:13:6: error [S106E]: a pack is declared with '...' before its name: '...T'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_multi.k":{13:5-13:5}:"..."
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_multi.k":{13:6-13:9}:""
// CHECK-NEXT: pack_spelling_multi.k:13:18: error [S106E]: a pack is declared with '...' before its name: '...xs'
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_multi.k":{13:13-13:13}:"..."
// CHECK-NEXT: fix-it:"{{.*}}pack_spelling_multi.k":{13:18-13:21}:""
// CHECK-NOT: {{error|warning}}
