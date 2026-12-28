// An operand that leaves its expression, to a `catch` arm or by a labelled
// `break` or `continue`, while an object made for the same call is alive.
// The call's result, and the objects ended on either way out, are the same at
// every optimisation level.

import std::io::println

var ends:  i32      = 0
var table: [i32; 4] = [10, 20, 30, 40]

class Held {
    pub var n: i32

    fn Held(self, n: i32) {
        self.n = n
    }

    fn op finally(self) {
        ends = (ends * 10 + self.n) % 100003
    }

    @move fn Held(self, other: Self) = default
}

struct Pair {
    var a: i32
    var b: i64
}

struct TooBig {
    fn op panic (const self) -> string {
        return "too big"
    }
}

fn small(x: i32) panic -> i32 {
    if x > 2 {
        panic TooBig()
    }

    return x
}

fn half(x: i32) panic -> f64 {
    if x > 2 {
        panic TooBig()
    }

    return x as f64 + 0.5
}

fn add(h: Held, k: i32) -> i32 {
    return h.n + k
}

fn above(h: Held, k: i32) -> bool {
    return h.n + k > 4
}

eval fn pair(n: i32) -> Pair {
    return Pair { a: n, b: 1 }
}

fn join(a: i32, b: i32) -> i32 {
    return a * 10 + b
}

fn cell(a: Held, b: Held, k: i32) -> *i32 {
    return &table[((a.n + k) & 3) as usize]
}

fn count(xs: [i32;], k: i32) -> i32 {
    return (xs.size() as i32) * 10 + k
}

fn as_value(x: i32) -> i32 {
    return try add(Held(3), small(x)) catch => 40
}

fn in_operator(x: i32) -> i32 {
    var r = 0
    try {
        r = add(Held(1), small(x)) + add(Held(2), small(x + 1))
    } catch {
        r = 50
    }

    return r
}

fn pointer_result(x: i32) -> i32 {
    var sum = 0
    try {
        var *p = cell(Held(x), Held(x + 1), small(x))
        sum += *p
    } catch {
        sum = 55
    }

    return sum
}

fn in_condition(x: i32) -> i32 {
    try {
        if above(Held(3), small(x)) {
            return 1
        }

        return 2
    } catch {
        return 60
    }
}

fn slice_argument(x: i32) -> i32 {
    try {
        return count([1, 2, x], small(x)) + count([x], small(x))
    } catch {
        return 70
    }
}

fn cast_operand(x: i32) -> i32 {
    try {
        if half(x) as i32 > 1 {
            return 1
        }

        return 2
    } catch {
        return 80
    }
}

fn order_operand(x: i32) -> i32 {
    try {
        if (small(x) <=> 1) == (small(x) <=> 2) {
            return 1
        }

        return 2
    } catch {
        return 90
    }
}

fn field_operand(x: i32) -> i32 {
    try {
        var y = join(pair(1).a, small(x))
        return y + 5
    } catch {
        return 95
    }
}

fn in_closure(x: i32) -> i32 {
    var f = fn (k: i32) -> i32 { return try add(Held(5), small(k)) catch => 45 }
    return f(x)
}

fn plain_operand(x: i32) -> i32 {
    var r = 0
    try {
        r = join(join(x, 1), small(x))
    } catch {
        r = 65
    }

    return r
}

fn labelled_break(x: i32) -> i32 {
    var r = 0
    outer: for i in 0..3 {
        for j in 0..2 {
            r += add(Held(1), try small(x + i) catch => break outer)
        }
    }

    return r
}

fn labelled_continue(x: i32) -> i32 {
    var r = 0
    outer: for i in 0..3 {
        for j in 0..2 {
            r += add(Held(1), try small(x + i) catch => continue outer)
        }

        r += 100
    }

    return r
}

var step: i32 = 0

fn next() -> i32 {
    step += 1
    return step % 4
}

fn own_condition(x: i32) -> i32 {
    var r = 0
    step = x
    outer: while add(Held(1), try small(next()) catch => continue outer) < 3 {
        r += 1
    }

    return r
}

fn own_for_condition(x: i32) -> i32 {
    var r = 0
    outer: for var i = 0; add(Held(i), try small((x + i) % 4) catch => continue outer) < 4; i += 1 {
        r += 1
    }

    return r
}

fn main() -> i32 {
    for x in 1..4 {
        ends = 0
        var a = as_value(x)
        var b = in_operator(x)
        var c = in_condition(x)
        var p = pointer_result(x)
        println(f"call {x}: {a} {b} {c} {p} ends {ends}")
        ends = 0
        var d = slice_argument(x)
        var e = cast_operand(x)
        var o = order_operand(x)
        var f = in_closure(x)
        println(f"kind {x}: {d} {e} {o} {f} ends {ends}")
        ends = 0
        println(f"field {x}: {field_operand(x)} {plain_operand(x)}")
        var g = labelled_break(x)
        var h = labelled_continue(x)
        println(f"loop {x}: {g} {h} ends {ends}")
        ends = 0
        var m = own_condition(x)
        var n = own_for_condition(x)
        println(f"own {x}: {m} {n} ends {ends}")
    }

    return 0
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -f %t.0.exe %t.1.exe %t.2.exe %t.3.exe
// RUN: %kairo %s -O0 -o %t.0.exe --cache-dir %t.d0
// RUN: %t.0.exe | %FileCheck %s
// RUN: %kairo %s -O1 -o %t.1.exe --cache-dir %t.d1
// RUN: %t.1.exe | %FileCheck %s
// RUN: %kairo %s -O2 -o %t.2.exe --cache-dir %t.d2
// RUN: %t.2.exe | %FileCheck %s
// RUN: %kairo %s -O3 -o %t.3.exe --cache-dir %t.d3
// RUN: %t.3.exe | %FileCheck %s
// CHECK:      call 1: 4 6 2 30 ends {{[0-9]+}}
// CHECK-NEXT: kind 1: 42 2 2 6 ends {{[0-9]+}}
// CHECK-NEXT: field 1: 16 111
// CHECK-NEXT: loop 1: 10 210 ends {{[0-9]+}}
// CHECK-NEXT: own 1: 0 3 ends {{[0-9]+}}
// CHECK-NEXT: call 2: 5 50 1 10 ends {{[0-9]+}}
// CHECK-NEXT: kind 2: 44 1 2 7 ends {{[0-9]+}}
// CHECK-NEXT: field 2: 17 212
// CHECK-NEXT: loop 2: 6 106 ends {{[0-9]+}}
// CHECK-NEXT: own 2: 2 2 ends {{[0-9]+}}
// CHECK-NEXT: call 3: 40 50 60 55 ends {{[0-9]+}}
// CHECK-NEXT: kind 3: 70 80 90 45 ends {{[0-9]+}}
// CHECK-NEXT: field 3: 95 65
// CHECK-NEXT: loop 3: 0 0 ends {{[0-9]+}}
// CHECK-NEXT: own 3: 2 2 ends {{[0-9]+}}

// The jump goes by way of a label ahead of its statement, in the list the
// arm's label is in. A call that takes numbers alone holds no object, and its
// jump goes to the arm.
// RUN: { %kairo %s --print-ir-no-deps 2>/dev/null || true; } | %FileCheck %s --check-prefix=IR
// IR-LABEL: in_operator(signed int x) noexcept {
// IR: if(false) {
// IR-NEXT: __kairo_pad[[P:[0-9]+]]:;
// IR-NEXT: goto __kairo_catch[[C:[0-9]+]];
// IR: goto __kairo_pad[[P]];
// IR: goto __kairo_pad[[P]];
// IR: __kairo_catch[[C]]:;
// IR-LABEL: field_operand(signed int x) noexcept {
// IR: if(false) {
// IR-NEXT: __kairo_pad[[F:[0-9]+]]:;
// IR-NEXT: goto __kairo_catch[[E:[0-9]+]];
// IR: goto __kairo_pad[[F]];
// IR: __kairo_catch[[E]]:;
// IR-LABEL: plain_operand(signed int x) noexcept {
// IR-NOT: __kairo_pad
// IR: goto __kairo_catch
// IR-NOT: __kairo_pad
// IR-LABEL: labelled_break(signed int x) noexcept {
// IR: if(false) {
// IR-NEXT: __kairo_pad[[B:[0-9]+]]:;
// IR-NEXT: goto __kairo_brk[[L:[0-9]+]]_outer;
// IR: goto __kairo_pad[[B]];
// IR: __kairo_brk[[L]]_outer:;

// A `continue` in its own loop's condition has its label behind it only when
// the condition stands in the body.
// IR-LABEL: own_condition(signed int x) noexcept {
// IR: while(true) {
// IR-NEXT: if(false) {
// IR-NEXT: __kairo_pad[[W:[0-9]+]]:;
// IR-NEXT: goto __kairo_cont[[N:[0-9]+]]_outer;
// IR: goto __kairo_pad[[W]];
// IR: break;
// IR: __kairo_cont[[N]]_outer:;
