// A hole on an element in a generic body prints the element where it is:
// printing borrows, so a move-only element needs no copy, and one with a
// destructor is destroyed once, by its container. So does one on the value
// of a nullable the branch tested.
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe

var gone: i32 = 0

class Res {
    var n: i32
    fn Res(self, n: i32) {
        self.n = n
    }

    @move fn Res(self, other: Self) {
        self.n  = other.n
        other.n = 0
    }

    fn op finally(self) {
        if self.n != 0 {
            gone += 1
        }
    }

    pub fn repr(const self) -> string {
        return f"Res({self.n})"
    }
}

struct <T> Pair {
    var a: T
    var b: i32
}

fn <T> of_vector(const v: [T], i: usize) -> string {
    return f"<{v[i]}>"
}

fn <T> of_place(v: *[T]) -> string {
    return f"<{(*v)[0]}>"
}

fn <T> of_slice(const v: [T;]) -> string {
    return f"<{v[0]}>"
}

fn <T> of_array(const v: [T; 2]) -> string {
    return f"<{v[1]}>"
}

fn <T> of_map(const m: {i32: T}) -> string {
    return f"<{m[1]}>"
}

fn <T> of_field(const v: [Pair<T>]) -> string {
    return f"<{v[0].a} {v[0].b}>"
}

fn <T> of_narrowed(const x: T?) -> string {
    if x? {
        return f"<{x}>"
    }

    return "none"
}

fn <T> of_nullable(const v: [T?; 2]) -> string {
    var out = ""
    for x in v {
        if x? {
            out += f"<{x}>"
        }
    }

    return out
}

fn <T> twice(const v: [T]) -> string {
    return f"{v[0]}{v[1]}{v[0]}"
}

fn strings() -> i32 {
    var v: [string] = ["a", "b"]
    if of_vector(v, 1) != "<b>" || of_place(&v) != "<a>" {
        return 1
    }

    if of_slice(v[0..1]) != "<a>" || twice(v) != "aba" {
        return 2
    }

    var a: [string; 2] = ["a", "b"]
    if of_array(a) != "<b>" {
        return 3
    }

    var m: {i32: string} = {1: "one"}
    if of_map(m) != "<one>" {
        return 4
    }

    var p: [Pair<string>] = [Pair<string> { a: "x", b: 2 }]
    if of_field(p) != "<x 2>" {
        return 5
    }

    // nothing was moved out of them
    if v[0] != "a" || m[1] != "one" || p[0].a != "x" {
        return 6
    }

    return 0
}

fn records() -> i32 {
    {
        var v: [Res]
        v.push(Res(1))
        v.push(Res(2))
        if of_vector(v, 1) != "<Res(2)>" || of_place(&v) != "<Res(1)>" {
            return 11
        }

        if of_slice(v[0..1]) != "<Res(1)>" || twice(v) != "Res(1)Res(2)Res(1)" {
            return 12
        }

        var q: [Res?; 2] = [Res(3), null]
        if of_nullable(q) != "<Res(3)>" {
            return 15
        }

        var r: Res? = Res(4)
        if of_narrowed(r) != "<Res(4)>" {
            return 16
        }

        if gone != 0 || v[0].n != 1 {
            return 13
        }
    }

    return if (gone == 4) => (0) else => 14
}

fn main() -> i32 {
    var n: [i32] = [4, 5]
    if of_vector(n, 1) != "<5>" || twice(n) != "454" {
        return 20
    }

    var s = strings()
    if s != 0 {
        return s
    }

    return records()
}
