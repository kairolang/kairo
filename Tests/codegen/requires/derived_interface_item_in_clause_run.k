// `I::Item` in a `requires` clause of a class, an extension and a function
// resolves when `I` is bound by an interface that derives the one declaring
// `Item`. The clause makes `I::Item` and `*const I::Target` one type.

interface Source {
    type Item
    fn next(self) -> Self::Item?
}

interface PointerSource derives Source {
    type Target
}

class <I impl PointerSource> Walker requires __builtin_is_same<I::Item, *const I::Target>() {
    priv var it: I
}

extend <I impl PointerSource> Walker<I> impl Source requires __builtin_is_same<I::Item, *const I::Target>() {
    type Item = I::Target
    fn next(self) -> I::Target? {
        return null
    }
}

fn <I impl PointerSource> one(i: I) -> i32 requires __builtin_is_same<I::Item, *const I::Target>() {
    return 1
}

struct <T> Cell {
    var v: T
}

extend <T> Cell<T> impl Source {
    type Item = *const T
    fn next(self) -> *const T? = null
}

extend <T> Cell<T> impl PointerSource {
    type Target = T
}

fn main() -> i32 {
    var w = Walker<Cell<i32>>{it: Cell<i32>{v: 1}}
    return one(Cell<i32>{v: 1}) - 1
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
