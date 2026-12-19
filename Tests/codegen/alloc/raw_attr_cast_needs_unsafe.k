// A typed raw pointer from @alloc(size:, align:) needs a cast, and the cast to
// unsafe *T requires an unsafe context. The std::alloc / std::free names the
// language pages once used do not exist (R025E).

fn main() -> i32 {
    var raw: unsafe *i32 = @alloc(size: 4, align: 4) as unsafe *i32
    return 0
}

fn gone() {
    var p: unsafe *i32 = unsafe std::alloc<i32>(4)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --error-format=basic 2>&1 || true; } | %FileCheck %s
// CHECK: raw_attr_cast_needs_unsafe.k:6:28: error [SC023E]: cast to 'unsafe *i32' requires an unsafe context
// CHECK: raw_attr_cast_needs_unsafe.k:11:38: error [R025E]: no member named 'alloc' in module 'std'
