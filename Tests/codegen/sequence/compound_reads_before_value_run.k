// `x op= y` is `x = x op y` with `x` evaluated once: the old value is read
// before the value runs, on every builtin operator and every place. Each value
// here writes the place it is assigned to. The calls in a place run once.

ffi "c++" import "compound_bits.h"

import std::io::println

var    x:      i32         = 0
static kept:   i32         = 0
var    other:  i32         = 1
var    gp:     *i32        = &x
var    idx:    usize       = 1
var    lane:   usize       = 1
var    places: i32         = 0
var    arr:    [i32; 3]    = [0, 0, 0]
var    tp:     (i32, f64)  = (0, 0.0)
var    bits:   Bits
var    items:  [i32; 4]    = [1, 2, 3, 4]
var    cursor: unsafe *i32 = unsafe &items[0]

var b8:     u8   = 0
var w64:    i64  = 0
var w128:   u128 = 0
var flag:   bool = false
var by:     byte = 0
var narrow: f32  = 0.0
var wide:   f64  = 0.0
var quad:   f128 = 0.0

type I4 = __builtin_i32x4
type F4 = __builtin_f32x4
type M4 = __builtin_m32x4

var vi: I4
var vf: F4
var vm: M4 = [false, false, false, false]

fn set_at(p: *i32) -> i32 {
    *p = 101
    return 3
}

fn set_x() -> i32 {
    x = 101
    return 3
}

fn set_kept() -> i32 {
    kept = 101
    return 3
}

fn repoint() -> i32 {
    gp = &other
    return 3
}

fn set_arr() -> i32 {
    arr[1] = 101
    return 3
}

fn move_idx() -> i32 {
    idx = 2
    return 3
}

fn set_tp() -> i32 {
    tp.0 = 101
    return 3
}

fn set_tpf() -> f64 {
    tp.1 = 101.0
    return 2.0
}

fn set_a() -> i32 {
    bits.a = 101
    return 3
}

fn set_b() -> u32 {
    bits.b = 101
    return 3
}

fn step_cursor() -> i32 {
    cursor = unsafe &items[2]
    return 1
}

fn set_b8() -> u8 {
    b8 = 101
    return 3
}

fn set_w64() -> i64 {
    w64 = 101
    return 3
}

fn set_w128() -> u128 {
    w128 = 101
    return 3
}

fn set_flag(give: bool) -> bool {
    flag = true
    return give
}

fn set_by() -> byte {
    by = 101
    return 3
}

fn set_narrow() -> f32 {
    narrow = 101.0
    return 2.0
}

fn set_wide() -> f64 {
    wide = 101.0
    return 2.0
}

fn set_quad() -> f128 {
    quad = 101.0
    return 2.0
}

fn set_vi() -> I4 {
    vi = __builtin_simd_splat<I4>(101)
    return __builtin_simd_splat<I4>(3)
}

fn set_vi_count() -> i32 {
    vi = __builtin_simd_splat<I4>(101)
    return 3
}

fn set_vf() -> F4 {
    vf = __builtin_simd_splat<F4>(101.0)
    return __builtin_simd_splat<F4>(2.0)
}

fn move_lane() -> f32 {
    lane = 2
    vf   = __builtin_simd_splat<F4>(101.0)
    return 2.0
}

fn set_vm() -> M4 {
    vm = [true, true, true, true]
    return [false, false, false, false]
}

fn at() -> usize {
    places += 1
    return 1
}

fn ptr() -> *i32 {
    places += 1
    return &x
}

struct Cell {
    var n: i32 = 0
}

var cell = Cell {}

fn cell_ptr() -> *Cell {
    places += 1
    return &cell
}

fn set_cell() -> i32 {
    cell.n = 101
    return 3
}

class Own {
    pub var n:    i32
    pub var d:    f64
    pub var made: i32

    fn Own(self) {
        self.n    = 7
        self.d    = 7.0
        self.made = 7
        self.made |= self.bump_made()
    }

    fn bump_made(self) -> i32 {
        self.made = 101
        return 3
    }

    fn bump_n(self) -> i32 {
        self.n = 101
        return 3
    }

    fn bump_d(self) -> f64 {
        self.d = 101.0
        return 2.0
    }

    fn run(self) {
        self.n |= self.bump_n()
        self.d += self.bump_d()
        println(f"self {self.n} {self.d} ctor {self.made}")
    }
}

// An operator the type declares takes the left side by reference.
class Acc {
    pub var n: i32
    fn Acc(self) {
        self.n = 7
    }

    fn op |=(self, v: i32) {
        self.n |= v
    }
}

var acc = Acc()

fn set_acc() -> i32 {
    acc.n = 101
    return 3
}

interface Joins {
    fn op |(const self, o: Self) -> Self
}

// On a type parameter the operator is the bound's.
fn <T impl Joins> join(p: *T, f: fn(*T) -> T) {
    *p |= f(p)
}

struct Boom {
    var n: i32 = 0
}

fn set_or_panic() panic -> i32 {
    if x == 9 {
        panic Boom {}
    }

    x = 101
    return 3
}

fn panicking() panic {
    x = 7
    x |= set_or_panic()
    println(f"panicking value {x}")
}

fn scalars() {
    b8 = 7
    b8 |= set_b8()
    w64 = 7
    w64 &= set_w64()
    w128 = 7
    w128 ^= set_w128()
    println(f"ints {b8} {w64} {w128}")

    flag = false
    flag |= set_flag(false)
    print_flag("|=")
    flag = false
    flag &= set_flag(true)
    print_flag("&=")
    flag = false
    flag ^= set_flag(false)
    print_flag("^=")
    by = 7
    by |= set_by()
    println(f"byte {by as i32}")

    narrow = 7.0
    narrow += set_narrow()
    wide = 7.0
    wide -= set_wide()
    quad = 7.0
    quad *= set_quad()
    println(f"floats {narrow} {wide} {quad as f64}")
    wide = 7.0
    wide /= set_wide()
    println(f"divided {wide}")
}

fn print_flag(const what: string) {
    println(f"bool {what} {flag}")
}

fn variables() {
    var local: i32 = 7
    local |= set_at(&local)
    x = 7
    x &= set_x()
    var g = x
    x = 7
    x ^= set_x()
    kept = 7
    kept |= set_kept()
    println(f"local {local} global {g} {x} static {kept}")

    x     = 7
    gp    = &x
    other = 1
    *gp |= repoint()
    println(f"repointed {x} {other}")

    arr[1] = 7
    arr[1] ^= set_arr()
    var first = arr[1]
    arr[1] = 7
    arr[2] = 64
    idx    = 1
    arr[idx] |= move_idx()
    println(f"array {first} {arr[1]} {arr[2]}")

    tp.0 = 7
    tp.0 |= set_tp()
    tp.1 = 7.0
    tp.1 += set_tpf()
    println(f"tuple {tp.0} {tp.1}")

    bits.a = 7
    bits.a ^= set_a()
    bits.b = 7
    bits.b |= set_b()
    println(f"bit fields {bits.a} {bits.b}")

    cursor = unsafe &items[0]
    unsafe {
        cursor += step_cursor()
    }

    println(f"pointer {unsafe *cursor}")
}

fn calls_in_places() {
    places = 0
    arr[1] = 7
    arr[at()] |= set_arr()
    println(f"index {arr[1]} {places}")

    places = 0
    x      = 7
    *ptr() |= set_x()
    println(f"deref {x} {places}")

    places = 0
    cell.n = 7
    cell_ptr()->n ^= set_cell()
    println(f"field {cell.n} {places}")
}

fn lanes() {
    vi = __builtin_simd_splat<I4>(7)
    vi |= set_vi()
    println(f"int lanes {vi[0]}")
    vi = __builtin_simd_splat<I4>(7)
    vi += set_vi()
    println(f"int lanes {vi[0]}")
    vi = __builtin_simd_splat<I4>(7)
    vi <<= set_vi_count()
    println(f"int lanes {vi[0]}")
    vi = __builtin_simd_splat<I4>(7)
    vi[1] &= set_vi_count()
    println(f"int lane {vi[1]}")
    vf   = __builtin_simd_splat<F4>(7.0)
    lane = 1
    vf[lane] += move_lane()
    println(f"float lane {vf[1]} {vf[2]}")
    vf = __builtin_simd_splat<F4>(7.0)
    vf *= set_vf()
    println(f"float lanes {vf[0]}")
    vm = [false, false, false, false]
    vm |= set_vm()
    println(f"mask {vm[0]}")
}

// A value that steps or assigns its place runs after the read too.
fn steps() {
    var q: i32 = 7
    q |= q++
    var r: i32 = 7
    r |= ++r
    var s: f64 = 7.0
    var n: i32 = 7
    s += n++
    println(f"stepped {q} {r} {s} {n}")
}

fn beside() {
    x = 7
    var sum = x++ + set_x()
    println(f"beside a call {sum} {x}")
}

// Values that write nothing keep C++'s own operator.
fn loops(const bytes: [i32; 4], const reals: [f64; 4]) {
    var bitset: i32 = 0
    var total:  f64 = 0.0
    for var i: usize = 0; i < 4; ++i {
        bitset |= bytes[i]
        total += reals[i]
    }

    println(f"loop {bitset} {total}")
}

fn main() -> i32 {
    scalars()
    variables()
    var own = Own()
    own.run()
    acc |= set_acc()
    println(f"declared {acc.n}")
    calls_in_places()
    lanes()
    steps()
    beside()
    loops([1, 2, 4, 8], [1.0, 2.0, 3.0, 4.0])
    var j: i32 = 7
    join<i32>(
        &j,
        fn (p: *i32) -> i32 {
            *p = 101
            return 3
        },
    )

    println(f"type parameter {j}")
    try {
        panicking()
    } catch e: Boom {
        println("caught")
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.O0.exe %t.O2.exe
// RUN: %kairo %s -O0 -o %t.O0.exe
// RUN: %t.O0.exe | %FileCheck %s
// RUN: %kairo %s -O2 -o %t.O2.exe
// RUN: %t.O2.exe | %FileCheck %s
// CHECK: ints 7 1 4
// CHECK-NEXT: bool |= false
// CHECK-NEXT: bool &= false
// CHECK-NEXT: bool ^= false
// CHECK-NEXT: byte 7
// CHECK-NEXT: floats 9 5 14
// CHECK-NEXT: divided 3.5
// CHECK-NEXT: local 7 global 3 4 static 7
// CHECK-NEXT: repointed 7 1
// CHECK-NEXT: array 4 7 64
// CHECK-NEXT: tuple 7 9
// CHECK-NEXT: bit fields 4 7
// CHECK-NEXT: pointer 2
// CHECK-NEXT: self 7 9 ctor 7
// CHECK-NEXT: declared 103
// CHECK-NEXT: index 7 1
// CHECK-NEXT: deref 7 1
// CHECK-NEXT: field 4 1
// CHECK-NEXT: int lanes 7
// CHECK-NEXT: int lanes 10
// CHECK-NEXT: int lanes 56
// CHECK-NEXT: int lane 3
// CHECK-NEXT: float lane 9 101
// CHECK-NEXT: float lanes 14
// CHECK-NEXT: mask false
// CHECK-NEXT: stepped 7 15 14 8
// CHECK-NEXT: beside a call 10 101
// CHECK-NEXT: loop 15 10
// CHECK-NEXT: type parameter 7
// CHECK-NEXT: panicking value 7

// The values of the loop write nothing, so its text is C++'s operator.
// RUN: %kairo %s --print-ir-no-deps 2>&1 | %FileCheck %s --check-prefix=CXX
// CXX: (bitset |= bytes[
// CXX-NEXT: (total += reals[
