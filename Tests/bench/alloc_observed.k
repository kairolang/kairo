// alloc.k with the object observed: the pointer escapes through a compiler
// barrier (alloc_observed.h), so the create/destroy pair stays and the row
// measures the allocator. alloc.k keeps the elided form. Compare
// alloc_observed.cc and alloc_observed.rs, which are alloc.cc and alloc.rs
// (both already observe the allocation).
import builtin::base::alloc::*
ffi "c++" import "bench_env.h"
ffi "c++" import "alloc_observed.h"
class P2 { var a: i64  var b: i64  fn P2(self, a: i64, b: i64) { self.a = a; self.b = b } }
static sink: i64 = 0
fn main() -> i32 {
    var n = bench_n()
    for var i = 0; i < n; i += 1 {
        var *p = @create P2(i as i64, 2i64)
        unsafe bench_keep(p as unsafe *void)
        sink += p->a
        destroy<P2>(p)
    }
    return 0
}
