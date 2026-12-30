// Two C++ overloads that differ only in the `noexcept` of a function pointer are
// two functions, and a call takes the one C++ takes: the `noexcept` one for a
// function or a header's pointer that is `noexcept` and for an `@unwind(never)`
// pointer, the plain one for any other. The order of their declarations is no
// matter. A `noexcept` parameter alone takes either, and a Kairo override, whose
// parameter does not say it, hides both, and so does a method that is none

ffi "c++" import "cxx_noexcept_overload_run.hh"

import std::io::println

fn twice(x: i32) -> i32 {
    return 2 * x
}

@unwind
fn unwinds(x: i32) -> i32 {
    return x
}

fn <F impl Copy> through(f: F) -> i32 {
    return first(no_throw)
}

class Mine derives Virt {
    override fn f(self, g: unsafe fn(i32) -> i32) -> i32 {
        return 33
    }
}

class Hides derives Quiet {
    fn m(self, g: unsafe fn(i32) -> i32) -> i32 {
        return 44
    }

    fn keep(self, @inout g: unsafe fn(i32) -> i32) {
        g = twice
    }
}

class Below derives Hides {
}

fn main() -> i32 {
    var v: unsafe fn(i32) -> i32                = may_throw
    var u: @unwind(never) unsafe fn(i32) -> i32 = twice
    var q                                       = pair()
    var m                                       = M()
    var d                                       = Derived()
    println(f"header: {header_agrees()}")
    println(
        f"names: {first(no_throw)} {first(may_throw)} {first(c_fn)} {first(twice)} {first(unwinds)}",
    )

    println(f"order: {last(no_throw)} {last(v)} {first(no_throw)} {first(v)}")
    println(
        f"values: {first(get_quiet())} {first(get_plain())} {first(g_quiet)} {first(g_plain)} {first(q.q)} {first(q.p)} {first(u)}",
    )

    println(f"any: {any(no_throw)} {any(v)} {any(get_quiet())} {any(u)}")
    println(
        f"deduced: {deduced(no_throw)} {deduced(v)} {deduced(get_quiet())} {deduced(u)}",
    )

    println(
        f"result: {result(no_throw)} {result(v)} {result(get_quiet())} {result(twice)}",
    )

    println(f"two: {two(no_throw, 1)} {two(v, 1)}")
    println(
        f"by_ref: {by_ref(no_throw)} {by_ref(v)} {by_ref(get_quiet())} {by_ref(twice)}",
    )

    println(
        f"members: {m.m(no_throw)} {m.m(v)} {M::s(no_throw)} {M::s(v)} {M(no_throw).k} {M(v).k}",
    )

    println(f"base: {d.m(no_throw)} {d.m(v)} {d.m(get_plain())}")
    println(f"generic: {through(1)}")
    var f: unsafe fn(unsafe fn(i32) -> i32) -> i32 = first
    var l: unsafe fn(unsafe fn(i32) -> i32) -> i32 = last
    println(f"value: {unsafe f(v)} {unsafe l(v)} {run_first(first)}")
    println(f"only: {only(no_throw)} {only(v)}")
    var o: Mine
    println(f"override: {o.f(may_throw)} {o.f(no_throw)} {o.f(twice)} {o.f(get_quiet())}")
    var h: Hides
    var b: Below
    println(f"hides: {h.m(v)} {h.m(no_throw)} {h.m(twice)} {h.m(q.p)} {b.m(no_throw)}")
    h.keep(&v)
    println(f"inout: {unsafe v(21)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -O0 -o %t.exe -fsema-agreement --cache-dir %t.d 2>&1 | %FileCheck %s --check-prefix=AG --allow-empty
// AG-NOT: I012W
// RUN: %t.exe | %FileCheck %s --match-full-lines
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      header: true
// CHECK-NEXT: names: 2 1 1 2 1
// CHECK-NEXT: order: 2 1 2 1
// CHECK-NEXT: values: 2 1 2 1 2 1 2
// CHECK-NEXT: any: 2 1 2 2
// CHECK-NEXT: deduced: 2 1 2 2
// CHECK-NEXT: result: 2 1 2 2
// CHECK-NEXT: two: 2 1
// CHECK-NEXT: by_ref: 2 1 2 2
// CHECK-NEXT: members: 2 1 2 1 2 1
// CHECK-NEXT: base: 2 1 1
// CHECK-NEXT: generic: 2
// CHECK-NEXT: value: 1 1 1
// CHECK-NEXT: only: 2 2
// CHECK-NEXT: override: 33 33 33 33
// CHECK-NEXT: hides: 44 44 44 44 44
// CHECK-NEXT: inout: 42
