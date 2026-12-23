// An index is proven in range only where nothing in the loop body can write
// the loop variable: C++ that takes it by reference leaves the check.
ffi "c++" import "index_binder_forms.h"

import std::ctypes::c_char
import std::io::println

@no_inline
fn forward(xs: *const [i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        fw(i)
        s += (*xs)[i]
    }

    return s
}

@no_inline
fn template_ref(xs: *const [i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        lref(i)
        s += (*xs)[i]
    }

    return s
}

@no_inline
fn forward_pack(xs: *const [i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        fw_all(i)
        s += (*xs)[i]
    }

    return s
}

@no_inline
fn forward_twice(xs: *const [i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        pass_on(i)
        s += (*xs)[i]
    }

    return s
}

@no_inline
fn method_forward(xs: *const [i32; 4]) -> i32 {
    var s = 0
    var z = Z()
    for i in 0..4 {
        z.fwd(i)
        s += (*xs)[i]
    }

    return s
}

@no_inline
fn constructor(xs: *const [i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        var g = Grab(i)
        s += (*xs)[i]
    }

    return s
}

@no_inline
fn converting_cast(xs: *const [i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        var c = i as Conv
        s += (*xs)[i]
    }

    return s
}

@no_inline
fn reference_field(xs: *const [i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        var b = RefBox { r: i }
        b.r = 100
        s += (*xs)[i]
    }

    return s
}

@no_inline
fn function_value(xs: *const [i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        var g = put
        g(i)
        s += (*xs)[i]
    }

    return s
}

@no_inline
fn function_pointer(xs: *const [i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        unsafe {
            put_ptr(i)
        }

        s += (*xs)[i]
    }

    return s
}

@no_inline
fn swapped(xs: *const [i32; 4]) -> i32 {
    var s = 0
    var j = 100
    for i in 0..4 {
        cxx::std::swap(i, j)
        s += (*xs)[i]
    }

    return s
}

@no_inline
fn exchanged(xs: *const [i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        cxx::std::exchange(i, 100)
        s += (*xs)[i]
    }

    return s
}

@no_inline
fn address(xs: *const [i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        unsafe {
            var p = cxx::std::addressof(i)
            *p = 100
        }

        s += (*xs)[i]
    }

    return s
}

@no_inline
fn reference_wrapper(xs: *const [i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        var r = cxx::std::ref(i)
        r.get() = 100
        s += (*xs)[i]
    }

    return s
}

@no_inline
fn in_condition(xs: *const [i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        if fw(i) == 0 {
            s += 0
        }

        s += (*xs)[i]
    }

    return s
}

@no_inline
fn in_fstring(xs: *const [i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        var t = f"{fw(i)}"
        s += (*xs)[i]
    }

    return s
}

@no_inline
fn in_finally(xs: *const [i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        {
            finally {
                fw(i)
            }

            s += 0
        }

        s += (*xs)[i]
    }

    return s
}

@no_inline
fn in_nested_range(xs: *const [i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        for j in fw(i)..1 {
            s += 0
        }

        s += (*xs)[i]
    }

    return s
}

@no_inline
fn in_nested_header(xs: *const [i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        for var j: i32 = fw(i); j < 1; ++j {
            s += 0
        }

        s += (*xs)[i]
    }

    return s
}

@no_inline
fn in_match_arm(xs: *const [i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        match s {
            case 1000 { }
            default   { fw(i) }
        }

        s += (*xs)[i]
    }

    return s
}

@no_inline
fn in_eval_if(xs: *const [i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        eval if true {
            fw(i)
        }

        s += (*xs)[i]
    }

    return s
}

@no_inline
fn if_operand(xs: *const [i32; 4]) -> i32 {
    var s = 0
    var j = 0
    for i in 0..4 {
        fw(if s > -1000 => i else => j)
        s += (*xs)[i]
    }

    return s
}

@no_inline
fn unsafe_operand(xs: *const [i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        fw(unsafe i)
        s += (*xs)[i]
    }

    return s
}

@no_inline
fn paren_operand(xs: *const [i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        fw((i))
        s += (*xs)[i]
    }

    return s
}

/// `const int &` in C++ lets the callee cast `const` away, as `i` is not const
/// itself. The extent of `xs`, 4, is the bound that catches the write.
@no_inline
fn const_reference(xs: *const [i32; 4]) -> i32 {
    var s = 0
    for i in 0..4 {
        peek(i)
        s += (*xs)[i]
    }

    return s
}

@no_inline
fn run(k: u8, xs: *const [i32; 4]) -> i32 {
    if k == 'a' as u8 {
        return forward(xs)
    }

    if k == 'b' as u8 {
        return template_ref(xs)
    }

    if k == 'c' as u8 {
        return forward_pack(xs)
    }

    if k == 'd' as u8 {
        return forward_twice(xs)
    }

    if k == 'e' as u8 {
        return method_forward(xs)
    }

    if k == 'f' as u8 {
        return constructor(xs)
    }

    if k == 'g' as u8 {
        return converting_cast(xs)
    }

    if k == 'h' as u8 {
        return reference_field(xs)
    }

    if k == 'i' as u8 {
        return function_value(xs)
    }

    if k == 'j' as u8 {
        return function_pointer(xs)
    }

    if k == 'k' as u8 {
        return swapped(xs)
    }

    if k == 'l' as u8 {
        return exchanged(xs)
    }

    if k == 'm' as u8 {
        return address(xs)
    }

    if k == 'n' as u8 {
        return reference_wrapper(xs)
    }

    if k == 'o' as u8 {
        return in_condition(xs)
    }

    if k == 'p' as u8 {
        return in_fstring(xs)
    }

    if k == 'q' as u8 {
        return in_finally(xs)
    }

    if k == 'r' as u8 {
        return in_nested_range(xs)
    }

    if k == 's' as u8 {
        return in_nested_header(xs)
    }

    if k == 't' as u8 {
        return in_match_arm(xs)
    }

    if k == 'u' as u8 {
        return in_eval_if(xs)
    }

    if k == 'v' as u8 {
        return if_operand(xs)
    }

    if k == 'w' as u8 {
        return unsafe_operand(xs)
    }

    if k == 'x' as u8 {
        return paren_operand(xs)
    }

    if k == 'y' as u8 {
        return const_reference(xs)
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
// RUN: not --crash %t.exe u 2>&1 | %FileCheck %s
// RUN: not --crash %t.exe v 2>&1 | %FileCheck %s
// RUN: not --crash %t.exe w 2>&1 | %FileCheck %s
// RUN: not --crash %t.exe x 2>&1 | %FileCheck %s
// RUN: not --crash %t.exe y 2>&1 | %FileCheck %s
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
// RUN: not --crash %t.exe u 2>&1 | %FileCheck %s
// RUN: not --crash %t.exe v 2>&1 | %FileCheck %s
// RUN: not --crash %t.exe w 2>&1 | %FileCheck %s
// RUN: not --crash %t.exe x 2>&1 | %FileCheck %s
// RUN: not --crash %t.exe y 2>&1 | %FileCheck %s
// CHECK: index 100 is out of bounds for length 4
// CHECK-NOT: after
