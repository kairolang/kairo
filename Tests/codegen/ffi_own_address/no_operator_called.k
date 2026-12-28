// Nothing the compiler writes for a program, and nothing in the library, takes
// an address with C++'s '&' of a class: a header that deletes that operator for
// every class changes no program

ffi "c++" import "inputs/none.hh"

import std::io::println

enum Shape {
    Circle { radius: i32 },
    Named { name: string },
    Corners { points: [Point] },
    Empty,
}

interface Area {
    fn area(const self) -> i32
}

class Square impl Area {
    pub var side:  i32
    pub var name:  string
    pub var tags:  [string]
    pub var ratio: atomic i32

    pub fn Square(self, side: i32) {
        self.side = side
        if side > 3 {
            self.name = "big"
        } else {
            self.name = "small"
        }

        self.tags  = [self.name.copy(), f"{side}"]
        self.ratio = side
    }

    pub fn area(const self) -> i32 {
        return self.side * self.side
    }

    fn op finally (self) {
        self.tags.clear()
    }
}

struct <A, B> Pair {
    pub var a: A
    pub var b: B
}

extend Point {
    fn op ~(const self) -> i32 {
        return self.x + self.y
    }

    fn sum(const self) -> i32 {
        return self.x + self.y
    }
}

fn parse(s: string) panic -> i32 {
    if s.is_empty() {
        panic "empty"
    }

    return s.size() as i32
}

fn <T impl Area> total(items: *const [T]) -> i32 {
    var n = 0
    for const *i in *items {
        n += i->area()
    }

    return n
}

fn <T> text(const x: T) -> string {
    return f"{x}"
}

fn describe(s: *const Shape) -> string {
    match *s {
        case .Circle(const radius) {
            return f"circle {radius}"
        } case .Named(const name) {
            return f"named {name}"
        } case .Corners(const points) {
            return f"{points.size()} corners"
        } case .Empty {
            return "empty"
        }
    }
}

fn main() -> i32 {
    var s               = Shape::Circle { radius: 2 }
    var texts: [string] = []
    texts.push(describe(const &s))
    s = Shape::Named { name: "n" }
    texts.push(describe(const &s))
    var other = Shape::Corners { points: [make_point(1, 2), make_point(3, 4)] }
    s = other
    texts.push(describe(const &s))
    println(f"{texts}")

    var squares: [Square] = []
    squares.push(Square(2))
    squares.push(Square(5))
    println(f"{total(const &squares)} {squares[1].name} {squares[1].tags}")

    var points: {string: Point} = {}
    points["a"] = make_point(5, 6)
    points["b"] = make_point(7, 8)
    println(f"{~points["a"]} {points["b"].sum()}")

    var pair = Pair<Point, string> { a: make_point(9, 1), b: "p" }
    var *pp  = &pair
    var *pa  = &pp->a
    println(f"{pa->x} {pp->b}")

    var n: Point? = null
    n = make_point(1, 1)
    if n != null {
        println(f"{n.sum()}")
    }

    var held = "held"
    var show = fn () -> string { return f"{held} {pair.b}" }
    println(show())

    try {
        println(f"{parse("four")} {parse("")}")
    } catch e: string {
        println(f"caught {e}")
    }

    var order: [i32] = [3, 1, 2]
    order.sort()
    var names: [string] = ["b", "a"]
    names.sort()
    println(f"{order} {names}")

    var spot                  = (make_point(3, 4), "s")
    var spots: [(Point, i32)] = [(make_point(5, 6), 1), (make_point(7, 8), 2)]
    println(f"{spot} {spots} {text(spot)} {text(spots)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK:      ["circle 2", "named n", "2 corners"]
// CHECK-NEXT: 29 big ["big", "5"]
// CHECK-NEXT: 11 15
// CHECK-NEXT: 9 p
// CHECK-NEXT: 2
// CHECK-NEXT: held p
// CHECK-NEXT: caught empty
// CHECK-NEXT: [1, 2, 3] ["a", "b"]
// CHECK-NEXT: (Point @ 0x{{[0-9a-f]+}}, "s") [(Point @ 0x{{[0-9a-f]+}}, 1), (Point @ 0x{{[0-9a-f]+}}, 2)] (Point @ 0x{{[0-9a-f]+}}, "s") [(Point @ 0x{{[0-9a-f]+}}, 1), (Point @ 0x{{[0-9a-f]+}}, 2)]
