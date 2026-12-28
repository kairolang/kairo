// `s.to_arr()` and `s as [T; n]` copy a slice, a vector or an array into a
// new array where it is declared: a run-time length, a fixed one and one only
// the instance knows, numbers and strings, the element type written and
// inferred, in a generic body, from an empty slice and a temporary. The
// source is evaluated once and the copy is its own.

import std::io::println

var calls: i32 = 0

fn make(n: i32) -> [i32] {
    calls += 1
    var v: [i32]
    for i in 0..n {
        v.push(i + 1)
    }

    return v
}

fn sum(const s: [const i32;]) -> i32 {
    var t = 0
    for x in s {
        t += x
    }

    return t
}

fn three(const a: [i32; 3]) -> i32 {
    return a[0] * 100 + a[1] * 10 + a[2]
}

fn counted(n: usize, const a: [i32; n]) -> i32 {
    return sum(a) * 10 + n as i32
}

fn <T impl Copyable> last(const s: [const T;]) -> T {
    var a = s.to_arr()
    return copy(a[a.size() - 1])
}

fn <T impl Copyable, eval N: usize> firsts(const s: [const T;]) panic -> [T] {
    var a        = s as [T; N]
    var b        = s as [T; s.size()]
    var out: [T]
    out.push(copy(a[0]))
    out.push(copy(b[N - 1]))
    return out
}

struct Pair {
    var a: i32
    var b: i32
}

struct Holder {
    var items: [string]
}

fn numbers(s: [i32;]) panic {
    var a = s.to_arr()
    a[0] = 50
    const b           = s as [i32; 3]
    var   c: [i32; 3] = s as [i32; 3]
    c[2] += s[0]
    var n           = s.size()
    var d           = s as [i32; n]
    var e: [i32; n] = s as [i32; n]
    var f           = s.to_arr() as [i32; 3]
    println(
        f"{sum(a)} {sum(b)} {sum(c)} {sum(d)} {sum(e)} {sum(f)} {s[0]} {a.size()}",
    )
}

fn strings(const h: *Holder) panic {
    var a = h->items.to_arr()
    a[0].push_string("!")
    var b: [string; 2] = h->items as [string; 2]
    b[1].push_string("?")
    println(f"{a[0]}{a[1]} {b[0]}{b[1]} {h->items[0]}{h->items[1]}")
}

fn main() -> i32 {
    var v = [1, 2, 3]
    var h = Holder { items: ["ab", "cd"] }
    try {
        numbers(v)
        strings(&h)
        var w = firsts<string, 2>(h.items)
        var x = firsts<i32, 3>(v)
        var y = [4, 5, 6]
        println(f"{last<i32>(y)} {last(h.items)} {w[0]}{w[1]} {x[0]}{x[1]}")

        // a temporary is kept, an array converts both ways
        var t = make(4).to_arr()
        var u = make(3) as [i32; 3]
        var r = v as [i32; u.size()]
        var k = r as [i32; 3]
        println(f"{sum(t)} {sum(u)} {sum(r)} {sum(k)} {calls}")

        var none: [i32]
        var n0          = none.size()
        var z           = none.to_arr()
        var zz          = none as [i32; n0]
        println(f"{z.size()} {zz.size()}")

        var ps: [Pair] = [Pair { a: 1, b: 2 }, Pair { a: 3, b: 4 }]
        var pa         = ps.to_arr()
        println(f"{pa[1].b}")

        // an argument's array lives for the call, in a loop too
        for i in 0..2 {
            println(f"{i}")
            println_sum(v as [i32; 3])
        }

        var q = 0
        q = counted(3, v.to_arr())
        println(f"{q} {three(v)}")
    } catch e: ArraySizeError {
        println(f"not here {e.have} {e.need}")
    }

    return 0
}

fn println_sum(const a: [i32; 3]) {
    println(f"sum {three(a)}")
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      55 6 7 6 6 6 1 3
// CHECK-NEXT: ab!cd abcd? abcd
// CHECK-NEXT: 6 cd abcd 13
// CHECK-NEXT: 10 6 6 6 2
// CHECK-NEXT: 0 0
// CHECK-NEXT: 4
// CHECK-NEXT: 0
// CHECK-NEXT: sum 123
// CHECK-NEXT: 1
// CHECK-NEXT: sum 123
// CHECK-NEXT: 63 123
