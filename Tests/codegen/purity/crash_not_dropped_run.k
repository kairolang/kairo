// A crash inside a function of its inputs happens, and in its place: the call
// is not dropped when nothing reads its result, nor moved past a print. The
// number of arguments picks the case. Each must print its first line, crash,
// and never print the second.
import std::io

@no_inline fn div(a: i32, b: i32) -> i32 {
    return a / b
}

@no_inline fn rem(a: i32, b: i32) -> i32 {
    var r = a
    r %= b
    return r
}

@no_inline fn at(const a: [i32; 3], i: i32) -> i32 {
    return a[i]
}

@no_inline fn own_at(i: i32) -> i32 {
    var a: [i32; 3] = [4, 5, 6]
    return a[i]
}

@no_inline fn first(n: usize, const a: [i32; n]) -> i32 {
    return 7
}

@no_inline fn bytes(n: i32) -> usize {
    return sizeof [i32; n]
}

@no_inline fn calls_div(a: i32, b: i32) -> i32 {
    return div(a, b) + 1
}

@no_inline fn const_div(a: i32, b: i32) const -> i32 {
    return a / b
}

@no_inline @pure fn pure_div(a: i32, b: i32) -> i32 {
    return a / b
}

@no_inline fn const_at(i: i32) const -> i32 {
    var a: [i32; 3] = [4, 5, 6]
    return a[i]
}

@no_inline @pure fn pure_at(const a: [i32; 3], i: i32) -> i32 {
    return a[i]
}

@no_inline fn const_first(n: usize, const a: [i32; n]) const -> i32 {
    return 7
}

@no_inline @pure fn pure_first(n: usize, const a: [i32; n]) -> i32 {
    return 7
}

@no_inline fn const_calls(a: i32, b: i32) const -> i32 {
    return const_div(a, b) + 1
}

@no_inline fn const_local(n: i32) const -> i32 {
    var a: [i32; n]
    return 7
}

// The call comes before the print, and its result is read after it.
fn late_div(z: i32) -> i32 {
    var r = div(1, z)
    io::println("after")
    return r
}

fn late_at(const a: [i32; 3], i: i32) -> i32 {
    var r = at(a, i)
    io::println("after")
    return r
}

fn late_first(n: usize) -> i32 {
    var a: [i32; 3] = [1, 2, 3]
    var r           = first(n, a)
    io::println("after")
    return r
}

fn late_const(z: i32) -> i32 {
    var r = const_div(1, z)
    io::println("after")
    return r
}

fn late_pure(z: i32) -> i32 {
    var r = pure_div(1, z)
    io::println("after")
    return r
}

fn late_calls(z: i32) -> i32 {
    var r = calls_div(1, z)
    io::println("after")
    return r
}

fn main(argc: i32) -> i32 {
    var kind           = argc - 1
    var zero           = argc - argc
    var three          = zero + 3
    var len            = three as usize
    var a:    [i32; 3] = [1, 2, 3]

    io::println(f"case {kind} before")

    // the result is unused
    if kind == 1 {
        div(1, zero)
    }

    if kind == 2 {
        rem(1, zero)
    }

    if kind == 3 {
        at(a, three)
    }

    if kind == 4 {
        own_at(three)
    }

    if kind == 5 {
        first(len + 1, a)
    }

    if kind == 6 {
        bytes(zero - 1)
    }

    if kind == 7 {
        calls_div(1, zero)
    }

    if kind == 8 {
        const_div(1, zero)
    }

    if kind == 9 {
        pure_div(1, zero)
    }

    if kind == 10 {
        const_at(three)
    }

    if kind == 11 {
        pure_at(a, three)
    }

    if kind == 12 {
        const_first(len + 1, a)
    }

    if kind == 13 {
        pure_first(len + 1, a)
    }

    if kind == 14 {
        const_calls(1, zero)
    }

    if kind == 15 {
        const_local(zero - 1)
    }

    // the result is read after the print
    if kind == 16 {
        return late_div(zero)
    }

    if kind == 17 {
        return late_at(a, three)
    }

    if kind == 18 {
        return late_first(len + 1)
    }

    if kind == 19 {
        return late_const(zero)
    }

    if kind == 20 {
        return late_pure(zero)
    }

    if kind == 21 {
        return late_calls(zero)
    }

    io::println(f"case {kind} after")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -O0 -o %t.exe --cache-dir %t.d/o0
// RUN: %t.exe | %FileCheck %s --check-prefix=NONE
// RUN: for n in $(seq 21); do %t.exe $(seq $n) 2>&1; echo "exit $?"; done | %FileCheck %s --implicit-check-not=after
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: %t.o2.exe | %FileCheck %s --check-prefix=NONE
// RUN: for n in $(seq 21); do %t.o2.exe $(seq $n) 2>&1; echo "exit $?"; done | %FileCheck %s --implicit-check-not=after
// NONE: case 0 before
// NONE: case 0 after
// CHECK: case 1 before
// CHECK: division by zero
// CHECK: exit 134
// CHECK: case 2 before
// CHECK: division by zero
// CHECK: exit 134
// CHECK: case 3 before
// CHECK: index 3 is out of bounds for length 3
// CHECK: exit 134
// CHECK: case 4 before
// CHECK: index 3 is out of bounds for length 3
// CHECK: exit 134
// CHECK: case 5 before
// CHECK: argument has length 3, but parameter 'a' needs length 4
// CHECK: exit 134
// CHECK: case 6 before
// CHECK: array length -1 is negative
// CHECK: exit 134
// CHECK: case 7 before
// CHECK: division by zero
// CHECK: exit 134
// CHECK: case 8 before
// CHECK: division by zero
// CHECK: exit 134
// CHECK: case 9 before
// CHECK: division by zero
// CHECK: exit 134
// CHECK: case 10 before
// CHECK: index 3 is out of bounds for length 3
// CHECK: exit 134
// CHECK: case 11 before
// CHECK: index 3 is out of bounds for length 3
// CHECK: exit 134
// CHECK: case 12 before
// CHECK: argument has length 3, but parameter 'a' needs length 4
// CHECK: exit 134
// CHECK: case 13 before
// CHECK: argument has length 3, but parameter 'a' needs length 4
// CHECK: exit 134
// CHECK: case 14 before
// CHECK: division by zero
// CHECK: exit 134
// CHECK: case 15 before
// CHECK: array length -1 is negative
// CHECK: exit 134
// CHECK: case 16 before
// CHECK: division by zero
// CHECK: exit 134
// CHECK: case 17 before
// CHECK: index 3 is out of bounds for length 3
// CHECK: exit 134
// CHECK: case 18 before
// CHECK: argument has length 3, but parameter 'a' needs length 4
// CHECK: exit 134
// CHECK: case 19 before
// CHECK: division by zero
// CHECK: exit 134
// CHECK: case 20 before
// CHECK: division by zero
// CHECK: exit 134
// CHECK: case 21 before
// CHECK: division by zero
// CHECK: exit 134
