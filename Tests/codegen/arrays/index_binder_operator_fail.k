// An index is proven in range only where nothing in the loop body can write
// the loop variable: an operator that takes an operand to write to leaves
// the check, and so does a call that takes the variable by reference to
// const.
ffi "c++" import "index_binder_forms.h"

import std::ctypes::c_char
import std::io::println

struct P {
    var v: i32

    fn op + (self, @inout x: i32) -> i32 {
        x = 100
        return 0
    }
}

struct S {
    var v: i32

    fn op += (self, @inout x: i32) {
        x = 100
    }

    fn op == (self, @inout x: i32) -> bool {
        x = 100
        return true
    }

    fn op in (self, @inout x: i32) -> bool {
        x = 100
        return true
    }

    fn op [] (self, @inout x: i32) -> i32 {
        x = 100
        return 0
    }
}

struct Q {
    var v: i32

    fn op []= (self, @inout k: i32, v: i32) {
        k = 100
    }
}

struct R { var v: i32 }

extend i32 {
    fn op as (self) -> R {
        self = 100
        return R { v: 0 }
    }

    @implicit
    fn op as (self) -> S {
        self = 100
        return S { v: 0 }
    }

    fn op == (self, x: S) -> bool {
        self = 100
        return true
    }
}

@no_inline
fn plus(xs: *const [i32; 4]) -> i32 {
    var s = 0
    var z = P { v: 0 }
    for i in 0..4 {
        s += z + i
        s += (*xs)[i]
    }

    return s
}

@no_inline
fn compound(xs: *const [i32; 4]) -> i32 {
    var s = 0
    var z = S { v: 0 }
    for i in 0..4 {
        z += i
        s += (*xs)[i]
    }

    return s
}

@no_inline
fn equal(xs: *const [i32; 4]) -> i32 {
    var s = 0
    var z = S { v: 0 }
    for i in 0..4 {
        if z == i {
            s += 0
        }

        s += (*xs)[i]
    }

    return s
}

@no_inline
fn contains(xs: *const [i32; 4]) -> i32 {
    var s = 0
    var z = S { v: 0 }
    for i in 0..4 {
        if i in z {
            s += 0
        }

        s += (*xs)[i]
    }

    return s
}

@no_inline
fn subscript(xs: *const [i32; 4]) -> i32 {
    var s = 0
    var z = S { v: 0 }
    for i in 0..4 {
        s += z[i]
        s += (*xs)[i]
    }

    return s
}

@no_inline
fn setter_index(xs: *const [i32; 4]) -> i32 {
    var s = 0
    var q = Q { v: 0 }
    for i in 0..4 {
        q[i] = 5
        s += (*xs)[i]
    }

    return s
}

@no_inline
fn cast_receiver(xs: *const [i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        var w = i as R
        s += (*xs)[i]
    }

    return s
}

@no_inline
fn implicit_receiver(xs: *const [i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        var w: S = i
        s += (*xs)[i]
    }

    return s
}

@no_inline
fn equal_receiver(xs: *const [i32; 4]) -> i32 {
    var s = 0
    var z = S { v: 0 }
    for i in 0..4 {
        if i == z {
            s += 0
        }

        s += (*xs)[i]
    }

    return s
}

@no_inline
fn cxx_shift(xs: *const [i32; 4]) -> i32 {
    var s = 0
    var z = Z()
    for i in 0..4 {
        s += z >> i
        s += (*xs)[i]
    }

    return s
}

@no_inline
fn cxx_subscript(xs: *const [i32; 4]) -> i32 {
    var s = 0
    var z = Z()
    for i in 0..4 {
        s += z[i]
        s += (*xs)[i]
    }

    return s
}

@no_inline
fn cxx_plus(xs: *const [i32; 4]) -> i32 {
    var s = 0
    var z = Z()
    for i in 0..4 {
        s += z + i
        s += (*xs)[i]
    }

    return s
}

@no_inline
fn cxx_compound(xs: *const [i32; 4]) -> i32 {
    var s = 0
    var z = Z()
    for i in 0..4 {
        z += i
        s += (*xs)[i]
    }

    return s
}

@no_inline
fn cxx_equal(xs: *const [i32; 4]) -> i32 {
    var s = 0
    var z = Z()
    for i in 0..4 {
        if z == i {
            s += 0
        }

        s += (*xs)[i]
    }

    return s
}

@no_inline
fn cxx_free(xs: *const [i32; 4]) -> i32 {
    var s = 0
    var z = ZF()
    for i in 0..4 {
        s += z - i
        s += (*xs)[i]
    }

    return s
}

struct T {
    var v: i32
}

interface Shown {
    fn shown(const self) -> i32
}

/// `const self` is a reference to the variable, and C++ may write through it.
extend i32 {
    fn show(const self) -> i32 {
        return peek(self)
    }

    fn op == (const self, x: T) -> bool {
        return peek(self) == 0
    }

    fn op as (const self) -> T {
        peek(self)
        return T { v: 0 }
    }
}

extend i32 impl Shown {
    fn shown(const self) -> i32 {
        return peek(self)
    }
}

/// `const x: U` of a type parameter is a reference too.
fn <U impl Shown> show_of(const x: U) -> i32 {
    return x.shown()
}

@no_inline
fn const_self(xs: *const [i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        s += i.show()
        s += (*xs)[i]
    }

    return s
}

@no_inline
fn const_self_type(xs: *const [i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        s += i32::show(i)
        s += (*xs)[i]
    }

    return s
}

@no_inline
fn const_generic(xs: *const [i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        s += show_of(i)
        s += (*xs)[i]
    }

    return s
}

@no_inline
fn const_self_equal(xs: *const [i32; 4]) -> i32 {
    var s = 0
    var t = T { v: 0 }
    for i in 0..4 {
        if i == t {
            s += 1
        }

        s += (*xs)[i]
    }

    return s
}

@no_inline
fn const_self_cast(xs: *const [i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        var t = i as T
        s += (*xs)[i]
    }

    return s
}

@no_inline
fn run(k: u8, xs: *const [i32; 4]) -> i32 {
    if k == 'a' as u8 {
        return plus(xs)
    }

    if k == 'b' as u8 {
        return compound(xs)
    }

    if k == 'c' as u8 {
        return equal(xs)
    }

    if k == 'd' as u8 {
        return contains(xs)
    }

    if k == 'e' as u8 {
        return subscript(xs)
    }

    if k == 'f' as u8 {
        return setter_index(xs)
    }

    if k == 'g' as u8 {
        return cast_receiver(xs)
    }

    if k == 'h' as u8 {
        return implicit_receiver(xs)
    }

    if k == 'i' as u8 {
        return equal_receiver(xs)
    }

    if k == 'j' as u8 {
        return cxx_shift(xs)
    }

    if k == 'k' as u8 {
        return cxx_subscript(xs)
    }

    if k == 'l' as u8 {
        return cxx_plus(xs)
    }

    if k == 'm' as u8 {
        return cxx_compound(xs)
    }

    if k == 'n' as u8 {
        return cxx_equal(xs)
    }

    if k == 'o' as u8 {
        return cxx_free(xs)
    }

    if k == 'p' as u8 {
        return const_self(xs)
    }

    if k == 'q' as u8 {
        return const_self_type(xs)
    }

    if k == 'r' as u8 {
        return const_generic(xs)
    }

    if k == 's' as u8 {
        return const_self_equal(xs)
    }

    if k == 't' as u8 {
        return const_self_cast(xs)
    }

    return 0
}

fn main(argc: i32, argv: unsafe *unsafe *c_char) -> i32 {
    var xs: [i32; 4] = [1, 2, 3, 4]
    println(f"after {run(unsafe argv[1][0] as u8, &xs)}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -O0 -o %t.exe
// RUN: not --crash %t.exe a 2>&1 | %FileCheck %s
// RUN: not --crash %t.exe b 2>&1 | %FileCheck %s
// RUN: not --crash %t.exe c 2>&1 | %FileCheck %s
// RUN: not --crash %t.exe d 2>&1 | %FileCheck %s
// RUN: not --crash %t.exe e 2>&1 | %FileCheck %s
// RUN: not --crash %t.exe f 2>&1 | %FileCheck %s
// RUN: not --crash %t.exe g 2>&1 | %FileCheck %s
// RUN: not --crash %t.exe h 2>&1 | %FileCheck %s
// RUN: not --crash %t.exe i 2>&1 | %FileCheck %s
// RUN: not --crash %t.exe j 2>&1 | %FileCheck %s
// RUN: not --crash %t.exe k 2>&1 | %FileCheck %s
// RUN: not --crash %t.exe l 2>&1 | %FileCheck %s
// RUN: not --crash %t.exe m 2>&1 | %FileCheck %s
// RUN: not --crash %t.exe n 2>&1 | %FileCheck %s
// RUN: not --crash %t.exe o 2>&1 | %FileCheck %s
// RUN: not --crash %t.exe p 2>&1 | %FileCheck %s
// RUN: not --crash %t.exe q 2>&1 | %FileCheck %s
// RUN: not --crash %t.exe r 2>&1 | %FileCheck %s
// RUN: not --crash %t.exe s 2>&1 | %FileCheck %s
// RUN: not --crash %t.exe t 2>&1 | %FileCheck %s
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -o %t.exe
// RUN: not --crash %t.exe a 2>&1 | %FileCheck %s
// RUN: not --crash %t.exe b 2>&1 | %FileCheck %s
// RUN: not --crash %t.exe c 2>&1 | %FileCheck %s
// RUN: not --crash %t.exe d 2>&1 | %FileCheck %s
// RUN: not --crash %t.exe e 2>&1 | %FileCheck %s
// RUN: not --crash %t.exe f 2>&1 | %FileCheck %s
// RUN: not --crash %t.exe g 2>&1 | %FileCheck %s
// RUN: not --crash %t.exe h 2>&1 | %FileCheck %s
// RUN: not --crash %t.exe i 2>&1 | %FileCheck %s
// RUN: not --crash %t.exe j 2>&1 | %FileCheck %s
// RUN: not --crash %t.exe k 2>&1 | %FileCheck %s
// RUN: not --crash %t.exe l 2>&1 | %FileCheck %s
// RUN: not --crash %t.exe m 2>&1 | %FileCheck %s
// RUN: not --crash %t.exe n 2>&1 | %FileCheck %s
// RUN: not --crash %t.exe o 2>&1 | %FileCheck %s
// RUN: not --crash %t.exe p 2>&1 | %FileCheck %s
// RUN: not --crash %t.exe q 2>&1 | %FileCheck %s
// RUN: not --crash %t.exe r 2>&1 | %FileCheck %s
// RUN: not --crash %t.exe s 2>&1 | %FileCheck %s
// RUN: not --crash %t.exe t 2>&1 | %FileCheck %s
// CHECK: index 100 is out of bounds for length 4
// CHECK-NOT: after
