// A C++ type Kairo has no shape for, named through a typedef (`MP`), and
// the canonical type clang computes from it (`int S::*`: a fill's members,
// `std::move`'s return, a deduced argument handed back to C++) are one
// type. Each call below converts between the two spellings.

// DIAG-NOT: error

ffi "c++" import "typedef_opaque_alias.h"
ffi "c++" import "utility"
ffi "c++" import "vector"

fn <T> wrap(x: T) -> cxx::std::vector<T> {
    var v: cxx::std::vector<T>
    v.push_back(x)
    return v
}

fn main() -> i32 {
    // the typedef'd value moved into `MP&&`: std::move is filled at
    // `MP&` and returns the canonical type
    var m = mk()
    var a = take_rr(cxx::std::move(m)) // 4

    // a filled vector's members take the canonical type
    var v: cxx::std::vector<MP>
    v.push_back(mk())
    v.push_back(mk2())
    var b = take_v(v.front()) + take_cr(v.back()) // 4 + 3

    // a Kairo-written `MP` is the canonical type: into `MP&`, `const MP&`
    // and `MP` parameters, and assigned from the typedef'd value
    var x: MP = mk2()
    var c = take_lr(&x) + take_cr(x) + take_v(x) // 3 + 3 + 3

    // one deduced argument from each spelling: swap<MP> is filled
    var y = mk()
    cxx::std::swap(y, x)
    var d = take_v(y) * 10 + take_v(x) // 30 + 4

    // a typedef of the typedef names the same type
    var z = mk2()
    z = mk()
    // an instance deduced over the typedef'd type is the one a
    // Kairo-written `vector<MP>` names
    var w: cxx::std::vector<MP> = wrap(mk())
    w.push_back(mk2())
    var e = take_v(w.front()) + take_v(w.back()) // 4 + 3

    // const values of either spelling, and a `const MP&` read
    var c1 = cmk()
    var c2 = cmk2()
    var r  = cref()
    var f  = take_v(c1) + take_v(c2) + take_v(r) // 4 + 3 + 4

    // 4 + 7 + 9 + 34 + 4 + 7 + 11 = 76
    return a + b + c + d + take_v(z) + e + f
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 76
