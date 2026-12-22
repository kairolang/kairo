// The C++ of a generic that both holds and points to its T: the template every
// instance at a sized type is made from is the same text with and without an
// instance at `void`, which has a template of its own beside it.

struct <T> Span {
    var p: *T
    var n: usize
}

struct <T> Both {
    var v: T
    var p: *T
}

fn <T> count(const s: Span<T>, q: *T, d: T) -> usize {
    var held: T = d
    return s.n
}

fn main() -> i32 {
    var i: i32 = 0
    var b      = Both<i32> { v: 1, p: &i }
    if count(Span<i32> { p: b.p, n: 0 }, &i, 1) != 0 {
        return 1
    }

    eval if defined!(AT_VOID) {
        var u: void
        var c       = Both<void> { v: (), p: &u }
        return count(Span<void> { p: c.p, n: 0 }, c.p, u) as i32
    }

    return 0
}

// SIZED: template<class T> struct Both {
// SIZED: __kairo_m<T, 0, Both> v {
// SIZED: T* p {
// SIZED: template<class T> decltype(sizeof(0)) count(const::{{.*}}::Span<T>& s, T* q,::__kairo_param<T> d) noexcept;

// VOID: template<class T> requires(__is_same(__remove_cv(T),::__kairo_unit)) struct Both<T> {
// VOID: __kairo_m<T, 0, Both> v {
// VOID: void* p {
// VOID: template<class T> requires(__is_same(__remove_cv(T),::__kairo_unit)) decltype(sizeof(0)) count__kairo_void1(const::{{.*}}::Span<void>& s, void* q,::__kairo_param<T> d) noexcept;

// --- lit wiring ---
// RUN: { %kairo %s --print-cxx 2>&1 || true; } | %FileCheck %s --check-prefix=SIZED --implicit-check-not=__kairo_void1
// RUN: { %kairo %s -DAT_VOID --print-cxx 2>&1 || true; } | %FileCheck %s --check-prefix=SIZED
// RUN: { %kairo %s -DAT_VOID --print-cxx 2>&1 || true; } | %FileCheck %s --check-prefix=VOID
