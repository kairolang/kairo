// Storage that holds a temporary to the end of its statement starts with its
// flag cleared and nothing else written: a large class made in a loop is not
// zeroed on every pass, in a generic body either.

ffi "c++" import "temp_storage_not_zeroed.h"

interface Src {
    type Item
    fn one(const self, n: i32) -> Self::Item
    fn read(const self, const t: Self::Item) -> i32
}

struct Bigs {
    var k: i32
}

extend Bigs impl Src {
    type Item = Big
    fn one(const self, n: i32) -> Big {
        return unsafe make_big(n)
    }

    fn read(const self, const t: Big) -> i32 {
        return unsafe read_big(t)
    }
}

fn sums(k: i32) -> i32 {
    var s = 0
    for var i = 0; i < k; ++i {
        s += unsafe (read_big(make_big(i)) + next_int(i))
    }

    return s
}

fn <T impl Src> each(const t: T, k: i32) -> i32 {
    var s = 0
    for var i = 0; i < k; ++i {
        s += t.read(t.one(i)) + unsafe next_int(i)
    }

    return s
}

fn both(k: i32) -> i32 {
    return each(Bigs { k: 0 }, k)
}

fn main() { }

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d
// RUN: %kairo %s -w --emit=llvm-ir -O2 --target=x86_64-linux-gnu --cache-dir %t.d
// RUN: %FileCheck %s --check-prefix=IR < %t.d/temp_storage_not_zeroed.ll
// IR-LABEL: define {{.*}}@_ZN{{[0-9]+}}temp_storage_not_zeroed4sumsEi(
// IR-NOT: memset
// IR: {{call|invoke}} {{.*}}make_big
// IR-NOT: memset
// IR: {{^}}}
// IR-LABEL: define {{.*}}@_ZN{{[0-9]+}}temp_storage_not_zeroed4each
// IR-NOT: memset
// IR: {{call|invoke}} {{.*}}make_big
// IR-NOT: memset
// IR: {{^}}}
