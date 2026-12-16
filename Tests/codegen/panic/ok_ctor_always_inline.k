// A panicking function's Ok result is built by the panic result's lambda
// constructor, `Panic(vt<0>, F&& f)`, from a lambda at the `return`. Both
// take the result's address and both are always_inline: left to the
// ordinary inliner, they reach a caller that always-inlines the function
// after that caller's last SROA, and the result (48 bytes here) stays a
// stack slot the hot path stores the whole payload into. The always-inliner
// runs at -O0 too, so there `make` calls neither the constructor nor the
// lambda; at -O2 a caller keeps no slot for the result.
struct Big {
    var a: u64
    var b: u64
    var c: u64
    var d: u64
    var e: u64
}

struct Oops {
    var code: i32
}

var gate: u8 = 0

fn make(x: u64) panic(Oops) -> Big {
    if gate == 3 {
        panic Oops { code: 3 }
    }

    return Big { a: x + 1, b: x * 3, c: x * 5, d: x * 7, e: x * 9 }
}

@no_inline
fn first(x: u64) panic(Oops) -> u64 {
    return make(x).a
}

fn main() -> i32 {
    try {
        return first(4) as i32
    } catch e: Oops {
        return e.code
    }
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=CXX
// CXX: template<class F> {{.*}}always_inline{{.*}} constexpr Panic( ::__kairo_adt_variant<0>, F && f) noexcept: __kairo_tag(__kairo_Tag::Ok)
// CXX-LABEL: make(unsigned long x) noexcept {
// CXX: ,[&]() {{.*}}always_inline{{.*}}noexcept->{{.*}}::__kairo_Ok_t {

// REQUIRES: host-x86_64, host-linux
// RUN: rm -f %t.o0.ll %t.ll %t.exe
// RUN: %kairo %s -O0 --emit llvm-ir -o %t.o0.ll
// RUN: %FileCheck %s --check-prefix=O0 < %t.o0.ll
// O0-LABEL: define {{.*}}@_ZN{{.*}}ok_ctor_always_inline4makeEm(
// O0-NOT:   call {{.*}}__kairo_adt_variantILj0EEOT_
// O0-NOT:   call {{.*}}clEv
// O0:       ret void
// RUN: %kairo %s -O2 --emit llvm-ir -o %t.ll
// RUN: %FileCheck %s --check-prefix=O2 < %t.ll
// O2-LABEL: define {{.*}}@_ZN{{.*}}ok_ctor_always_inline5firstEm(
// O2-NOT:   alloca
// O2:       ret
// RUN: %kairo %s -O2 -o %t.exe
// RUN: %t.exe; test $? -eq 5
