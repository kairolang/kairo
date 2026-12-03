// What the debug info of a Kairo TU leaves out or marks: the compiler's
// temporaries (lowering's `__kairo_<hint><N>`, the operator lambdas' `__ka`
// and `__kb`, a generator's `__promise` and `__coro_frame`) are not there, nor
// the `__kairo_*` static flag members of a type; helpers the compiler wrote
// are artificial (an ADT's `__kairo_niche_test`), the user's own operators are
// not (`op +`, emitted as `__kairo_op_plus`); a method's receiver is `self`,
// not an artificial `this`. At -O0 and -O2. With the pass off the backend
// form shows: `this`, `__ka`, the flag members.

enum Shape {
    Circle { radius: f64 },
    Rect { w: i32, h: i32 },
}

struct Point {
    pub var x: i32
    pub var y: i32
}

extend Point {
    fn op +(self, other: Point) -> Point {
        return Point { x: self.x + other.x, y: self.y + other.y }
    }
}

class Counter {
    pub var n: i32 = 0

    fn bump(self, by: i32) -> i32 {
        self.n += by
        return self.n
    }
}

fn sum_slice(xs: [i32;]) -> i32 {
    var s = 0
    for x in xs {
        s += x
    }

    return s
}

fn count(n: i32) -> yield i32 {
    for var i = 0; i < n; ++i {
        yield i
    }
}

fn width(s: Shape) -> i32 {
    match s {
        case .Circle(const radius) {
            return radius as i32
        }
        case .Rect(const w, const h) {
            return w
        }
    }
}

fn main() -> i32 {
    var c     = Counter()
    var v: [i32] = [1, 2, 3]
    var total = c.bump(sum_slice(v))
    for i in count(3) {
        total += i
    }

    var a = Point { x: 1, y: 2 }
    var b = Point { x: 3, y: 4 }
    var p = a + b
    total += p.x + width(Shape::Rect { w: 2, h: 3 })
    return total - 15
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: dwarfdump
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s -g -O0 -c -o %t.d/o0.o --cache-dir %t.d/c
// RUN: %dwarfdump --debug-info %t.d/o0.o > %t.d/o0.txt
// RUN: %FileCheck %s --check-prefix=GONE < %t.d/o0.txt
// RUN: %FileCheck %s --check-prefix=SELF < %t.d/o0.txt
// RUN: %FileCheck %s --check-prefix=HELPER < %t.d/o0.txt
// RUN: %FileCheck %s --check-prefix=USER < %t.d/o0.txt
// RUN: %kairo %s -g -O2 -c -o %t.d/o2.o --cache-dir %t.d/c
// RUN: %dwarfdump --debug-info %t.d/o2.o | %FileCheck %s --check-prefix=GONE
//
// GONE:     DW_TAG_compile_unit
// GONE-NOT: DW_AT_name ("__ka")
// GONE-NOT: DW_AT_name ("__kb")
// GONE-NOT: DW_AT_name ("__promise")
// GONE-NOT: DW_AT_name ("__coro_frame")
// GONE-NOT: DW_AT_name ("__kairo_{{[a-z]+[0-9]+[a-z0-9_]*}}")
// GONE-NOT: DW_AT_name ("__kairo_trivial_dtor")
// GONE-NOT: DW_AT_name ("__kairo_niche_count")
//
// The receiver of `bump`'s definition: `self`, with no artificial flag before
// the next tag. The definition is the entry that refers to the method's
// declaration, or the one that carries the method's path itself.
// SELF:      {{DW_AT_specification[[:space:]]+\(.*bump.*\)|DW_AT_name[[:space:]]+\(".*::bump"\)}}
// SELF-NOT:  DW_TAG
// SELF:      DW_TAG_formal_parameter
// SELF-NEXT:   DW_AT_location
// SELF-NEXT:   DW_AT_name ("self")
// SELF-NOT:    DW_AT_artificial
// SELF:      DW_TAG
//
// HELPER:     DW_AT_name ("__kairo_niche_test")
// HELPER-NOT: DW_TAG
// HELPER:     DW_AT_artificial (true)
//
// USER:     DW_AT_name ("{{__kairo_op_plus|(Point::)?op \+}}")
// USER-NOT: DW_AT_artificial
// USER:     DW_TAG
//
// RUN: %kairo %s -g -O0 -c -o %t.d/off.o --cache-dir %t.d/c --disable-kairo-pass=debug-names
// RUN: %dwarfdump --debug-info %t.d/off.o | %FileCheck %s --check-prefix=OFF
// OFF-DAG: DW_AT_name ("this")
// OFF-DAG: DW_AT_name ("__ka")
// OFF-DAG: DW_AT_name ("__kairo_trivial_dtor")
