// A closure's own locals and by-value parameters move as a function's do:
// read for the last time, `x ?? y` moves `x` into the result, an `if` arm
// naming one moves it into the expression's value, a match over one owns
// its scrutinee (a `var` binder takes the payload), and a returned one
// moves out (moves.mdx, Last-use moves and if arms; nullables `??`).

class Box {
    pub var v: i32
    fn Box(self, v: i32) { self.v = v }
    @move
    fn Box(self, other: Self) = default
}

enum <K, V> Res { Found { key: K, value: V }, Empty }

fn coalesce_local() -> usize {
    var f = fn () -> usize {
        var r: string? = "abc"
        var t = r ?? ""
        return t.size()
    }

    return f()
}

fn coalesce_param() -> usize {
    var f = fn (r: string?) -> usize {
        var t = r ?? ""
        return t.size()
    }

    return f("ab")
}

fn coalesce_returned() -> usize {
    var f = fn () -> string {
        var r: string? = "abcde"
        return r ?? ""
    }

    return f().size()
}

fn if_arm(c: bool) -> i32 {
    var f = fn (k: bool) -> i32 {
        var a = Box(1)
        var b = Box(2)
        var r = if (k) => (a) else => b
        return r.v
    }

    return f(c)
}

fn binder() -> usize {
    var f = fn () -> usize {
        var r = Res<i32, string>::Found { key: 1, value: "abcd" }
        var s = match r {
            case .Found(var value) => value
            default                => "none"
        }

        return s.size()
    }

    return f()
}

fn returned_local() -> i32 {
    var f = fn () -> Box {
        var b = Box(7)
        return b
    }

    var b = f()
    return b.v
}

fn returned_param() -> i32 {
    var f = fn (b: Box) -> Box {
        return b
    }

    return f(Box(8)).v
}

fn main() -> i32 {
    // 3 + 2 + 5 + 4, then 1 + 7 + 8
    var n = (coalesce_local() + coalesce_param() + coalesce_returned() + binder()) as i32
    return n + if_arm(true) + returned_local() + returned_param()
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 30
