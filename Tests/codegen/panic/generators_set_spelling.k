// The C++ of a generator's handle: its own members name the set the
// instance was formed with (a pack no sorting alias can deduce through),
// and a user's set that mixes a parameter with a named error is ordered by
// C++ at each instance.
struct E1 { var code: i32 }

fn <E> with_e1(n: i32, e: E) panic(E, E1) -> yield i32 {
    if n < 0 {
        panic e
    }

    yield n
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --print-ir | %FileCheck %s
// CHECK: CODEGEN C++: {{.*}}coro/generator.k
// CHECK-NOT: __kairo_pset<
// CHECK: ::builtin::coro::generator::PanicYield<T, E ...> get_return_object() noexcept;
// CHECK: PanicYield<T, E ...>::PanicYield({{.*}}PanicYield<T, E ...> && other) noexcept
// CHECK: template<class ... F> inline PanicYield<T, E ...>::PanicYield({{.*}}PanicYield<T, F ...> other) noexcept
// CHECK-NOT: __kairo_pset<
// CHECK: CODEGEN C++: {{.*}}generators_set_spelling.k
// CHECK: __kairo_pset<{{.*}}PanicYield, signed int, E, {{.*}}E1> with_e1
