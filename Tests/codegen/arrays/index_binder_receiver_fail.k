// An index is proven in range only where nothing in the loop body can write
// the loop variable: a method with a writable `self`, however it is called,
// and a pointer to the variable leave the check. So do an inclusive range, a
// runtime array and a lane vector.
import std::ctypes::c_char
import std::io::println

extend i32 {
    fn bump(self) {
        self = 100
    }

    fn <T> gen(self, x: T) {
        self = 100
    }
}

extend usize {
    fn far(self) {
        self = 100
    }
}

interface Up {
    fn up(self)
}

extend i32 impl Up {
    fn up(self) {
        self = 100
    }
}

fn <T impl Up> lift(@inout x: T) {
    Up::up(x)
}

@no_inline
fn type_call(xs: *const [i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        i32::bump(i)
        s += (*xs)[i]
    }

    return s
}

@no_inline
fn interface_call(xs: *const [i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        Up::up(i)
        s += (*xs)[i]
    }

    return s
}

@no_inline
fn method(xs: *const [i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        i.bump()
        s += (*xs)[i]
    }

    return s
}

@no_inline
fn generic_method(xs: *const [i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        i.gen(1u8)
        s += (*xs)[i]
    }

    return s
}

@no_inline
fn generic_inout(xs: *const [i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        lift(&i)
        s += (*xs)[i]
    }

    return s
}

@no_inline
fn captured_pointer(xs: *const [i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        var c = fn ()|*i| { *i = 100 }
        c()
        s += (*xs)[i]
    }

    return s
}

@no_inline
fn captured_all(xs: *const [i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        var c = fn ()|*| { *i = 100 }
        c()
        s += (*xs)[i]
    }

    return s
}

@no_inline
fn const_captured(xs: *const [i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        var c = fn ()|const *i| {
            unsafe {
                *(i as unsafe *i32) = 100
            }
        }

        c()
        s += (*xs)[i]
    }

    return s
}

@no_inline
fn const_address(xs: *const [i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        unsafe {
            var p = (const &i) as unsafe *i32
            *p = 100
        }

        s += (*xs)[i]
    }

    return s
}

@no_inline
fn inclusive(xs: *const [i32; 4]) -> i32 {
    var s = 0
    for i in 0..=3 {
        i32::bump(i)
        s += (*xs)[i]
    }

    return s
}

@no_inline
fn sized(n: usize) -> i32 {
    var a: [i32; n]
    var s           = 0
    for i in 0..a.size() {
        usize::far(i)
        s += a[i]
    }

    return s
}

fn runtime_array(xs: *const [i32; 4]) -> i32 {
    return sized(4)
}

@no_inline
fn lane_sum(v: __builtin_i32x4) -> i32 {
    var s = 0
    for i in 0..4 {
        i32::bump(i)
        s += v[i]
    }

    return s
}

fn lanes(xs: *const [i32; 4]) -> i32 {
    var v: __builtin_i32x4 = [1, 2, 3, 4]
    return lane_sum(v)
}

fn each(xs: *const [i32; 4]) -> yield i32 {
    for i in 0..4 {
        i32::bump(i)
        yield (*xs)[i]
    }
}

fn generator(xs: *const [i32; 4]) -> i32 {
    var s = 0
    for x in each(xs) {
        s += x
    }

    return s
}

fn handed_out(xs: *const [i32; 4], out: *i32) -> yield i32 {
    for i in 0..4 {
        yield i
        *out += (*xs)[i]
    }
}

/// `yield i` gives its caller a pointer to `i`. The extent of `xs`, 4, is the
/// bound that catches the write, when the generator goes on.
@no_inline
fn yielded(xs: *const [i32; 4]) -> i32 {
    var s = 0
    for *p in handed_out(xs, &s) {
        *p = 100
    }

    return s
}

/// `a ?? i` is `i` itself where `a` is null, not a copy.
@no_inline
fn coalesced(xs: *const [i32; 4]) -> i32 {
    var s       = 0
    var a: i32? = null
    for i in 0..4 {
        (a ?? i).bump()
        s += (*xs)[i]
    }

    return s
}

@no_inline
fn coalesced_twice(xs: *const [i32; 4]) -> i32 {
    var s       = 0
    var a: i32? = null
    var b: i32? = null
    for i in 0..4 {
        (a ?? b ?? i).bump()
        s += (*xs)[i]
    }

    return s
}

@no_inline
fn run(k: u8, xs: *const [i32; 4]) -> i32 {
    if k == 'a' as u8 {
        return type_call(xs)
    }

    if k == 'b' as u8 {
        return interface_call(xs)
    }

    if k == 'c' as u8 {
        return method(xs)
    }

    if k == 'd' as u8 {
        return generic_method(xs)
    }

    if k == 'e' as u8 {
        return generic_inout(xs)
    }

    if k == 'f' as u8 {
        return captured_pointer(xs)
    }

    if k == 'g' as u8 {
        return captured_all(xs)
    }

    if k == 'h' as u8 {
        return const_captured(xs)
    }

    if k == 'i' as u8 {
        return const_address(xs)
    }

    if k == 'j' as u8 {
        return inclusive(xs)
    }

    if k == 'k' as u8 {
        return runtime_array(xs)
    }

    if k == 'l' as u8 {
        return lanes(xs)
    }

    if k == 'm' as u8 {
        return generator(xs)
    }

    if k == 'n' as u8 {
        return yielded(xs)
    }

    if k == 'o' as u8 {
        return coalesced(xs)
    }

    if k == 'p' as u8 {
        return coalesced_twice(xs)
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
// CHECK: index 100 is out of bounds for length 4
// CHECK-NOT: after
