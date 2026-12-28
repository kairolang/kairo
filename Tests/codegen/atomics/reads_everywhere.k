// Wherever a value can stand, an atomic stands for the value it has: the same
// program over plain variables prints the same.

import std::io::println

extend i64 {
    fn tripled(const self) -> i64 {
        return self * 3
    }
}

enum Color {
    Red,
    Green,
    Blue,
}

enum Load {
    Empty,
    Full { v: i64 },
}

struct S {
    var a: i64 = 0
    var b: i32 = 0
}

class Held {
    pub var z: i64

    fn Held(self, z: i64) {
        self.z = z
    }
}

static total: atomic i64 = 3

fn taken(x: i64) -> i64 {
    return x
}

fn given(x: i64?) -> bool {
    return x?
}

fn <U> same(x: U) -> U {
    return x
}

fn returned(s: i64) -> i64 {
    var n: atomic i64 = s
    return n
}

fn returned_nullable(s: i64) -> i64? {
    var n: atomic i64 = s
    return n
}

fn returned_pair(s: i64) -> (i64, i64) {
    var n: atomic i64 = s
    return (n, 2)
}

fn yielded(s: i64) -> yield i64 {
    var n: atomic i64 = s
    yield n
    yield n + 1
}

fn sized(s: i64) -> i32 {
    var n: atomic i64 = s
    match n {
        case 1..3 {
            return 1
        } case 3 {
            return 2
        } default {
            return 0
        }
    }
}

fn integers(s: i64, w: i64?, yes: bool) {
    var   n:     atomic i64 = s
    var   other: atomic i64 = 7
    var   x                 = n
    var   y:     i64        = n
    const z                 = n
    println(f"{x} {y} {z} {n} {n:5} {n + 1} {n}")
    println(f"{n + 1} {1 + n} {n * n} {100 / n} {n / 2} {n % 2} {n - other}")
    println(
        f"{(1 as i64) << n} {n >> 1} {n & 2} {n | 4} {n ^ 1} {-n} {~n} {n ^^ 3}",
    )

    println(
        f"{n == 3} {3 == n} {n < 4 && n > 1} {n == other} {n < other} {n != other}",
    )

    println(f"{(n <=> 3) == Ordering::Equal} {(n <=> other) == Ordering::Less}")
    println(f"{n as i32} {n as f64} {n as i128} {n as u8}")
    println(
        f"{w ?? n} {w === n} {n in ((0 as i64)..5)} {(3 as i64) in ((0 as i64)..n)}",
    )

    println(f"{if (yes) => n else => 2} {if (n > 4) => n + 1 else => n}")
    println(
        f"{taken(n)} {given(n)} {same(n)} {same<i64>(n)} {n.tripled()} {total + total}",
    )

    println(
        f"{returned(n)} {returned_nullable(n) ?? 0} {returned_pair(n).0} {sized(n)}",
    )

    var sum: i64 = 0
    for i in 0..n {
        sum += i
    }

    for i in n..6 {
        sum += i
    }

    for i in 0..=n {
        sum += i
    }

    for i in yielded(n) {
        sum += i
    }

    while n > 5 {
        n -= 1
    }

    if n == 3 {
        sum += n
    }

    println(f"{sum}")

    var a: i64 = 0
    var b: i64 = 0
    a = b = n
    a += n
    var c = (n = 5)
    println(f"{a} {b} {c} {n}")
}

fn containers(s: i64, at: usize) {
    var n:     atomic i64   = s
    var m:     atomic usize = at
    var fixed: [i32; 4]     = [1, 2, 3, 4]
    var pair                = (n, 2)
    var nested              = (n, (n, 3))
    var two:   [i64; 2]     = [n, 2]
    var list:  [i64]        = [n, 2, n]
    var held                = S { a: n, b: 2 }
    var made                = Held(n)
    var full                = Load::Full { v: n }
    println(
        f"{fixed[n]} {list[m]} {pair.0} {nested.1.0} {two[0]} {held.a} {made.z}",
    )

    list.push(n)
    list[m] = n
    two[1]  = n
    held.a  = n
    println(
        f"{list.size()} {list[m]} {two[1]} {held.a} {list[m..].size()} {n in list}",
    )

    var map: {i64: i64} = {1: n}
    var set: {i64}      = {n, 2}
    println(f"{map[1]} {n in map} {set.size()} {n in set}")
    match full {
        case .Full(var v) {
            println(f"{v}")
        } default {
            println("empty")
        }
    }
}

fn others(small: i32, tiny: u8, c: char, yes: bool, d: f64, e: Color) {
    var i:    atomic i32   = small
    var u:    atomic u8    = tiny
    var k:    atomic char  = c
    var b:    atomic bool  = yes
    var f:    atomic f64   = d
    var g:    atomic f32   = 1.5
    var hue:  atomic Color = e
    var wide: i64          = i
    var real: f64          = i
    println(
        f"{wide} {real} {(i <=> 4) == Ordering::Less} {u + 1} {~u} {u << 1} {u < 4}",
    )

    println(
        f"{k} {k as u32} {k == 'a'} {b} {!b} {b && yes} {yes || b} {b == true} {b as i32}",
    )

    println(
        f"{f} {f:.2} {-f} {f + 1.0} {1.0 / f} {f < 1.0} {f as i32} {f as f32} {g as f64}",
    )

    println(f"{(f <=> 1.0) == Ordering::Greater} {f ^^ 2}")
    println(f"{hue == Color::Green} {hue as i32}")
    if b {
        println("yes")
    }

    while b {
        b = false
    }

    match hue {
        case .Red {
            println("red")
        } case .Green {
            println("green")
        } default {
            println("blue")
        }
    }
}

fn pointers(s: *S, x: *i64, none: *i64?) {
    var p:     atomic *S          = s
    var q:     atomic *i64        = x
    var o:     atomic *i64?       = none
    var u:     atomic unsafe *i64 = unsafe (x as unsafe *i64)
    var plain: unsafe *i64        = u
    println(f"{p->a} {p->b} {*q} {q == x} {o?} {o == null} {*(o ?? x)}")
    println(
        f"{unsafe u[0]} {unsafe *u} {u - plain} {u as usize == plain as usize}",
    )

    p->a = 8
    *q   = 9
    o    = x
    println(f"{s->a} {*x} {o?} {*unwrap!(o)}")
}

fn closures(s: i64) {
    var n: atomic i64 = s
    var read = fn () |*n| -> i64 {
        return *n
    }

    var id = fn (x: i64) || -> i64 {
        return x
    }

    println(f"{read()} {id(n)} {({ n })}")
}

fn main() -> i32 {
    integers(3, null, true)
    integers(6, 4, false)
    containers(1, 2)
    others(-3, 250, 'a', true, 2.5, Color::Green)
    var s      = S { a: 4, b: 5 }
    var x: i64 = 6
    pointers(&s, &x, null)
    closures(3)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// UNSUPPORTED: system-windows
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: sed 's/: *atomic /: /' %s > %t.d/plain.k
// RUN: %kairo %s -o %t.d/atomic.exe
// RUN: %kairo %t.d/plain.k -o %t.d/plain.exe
// RUN: %t.d/atomic.exe > %t.d/atomic.txt
// RUN: %t.d/plain.exe > %t.d/plain.txt
// RUN: diff %t.d/plain.txt %t.d/atomic.txt
// RUN: %FileCheck %s < %t.d/atomic.txt
// CHECK: 3 3 3 3
