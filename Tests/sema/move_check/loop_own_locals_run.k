// Loops whose bodies move only their own locals, left by every road: each
// local is destroyed exactly once, moved or not, and a generic body's last
// use of a local is a move on every iteration.
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe

var dropped: i32 = 0

class Tok {
    pub var id: i32 = 0
    fn Tok(self, id: i32) {
        self.id = id
    }

    @move fn Tok(self, other: Self) {
        self.id  = other.id
        other.id = 0
    }

    fn op finally(self) {
        if self.id != 0 {
            dropped += self.id
        }
    }
}

fn eat(t: Tok) -> i32 {
    return t.id
}

fn <T> pass(v: T) -> T {
    return v
}

fn <T> last_of(a: T, n: i32) -> T {
    var i:   i32 = 0
    var keep     = a
    loop {
        var x = pass(keep)
        if i == n {
            return x
        }

        keep = x
        i += 1
    }
}

// every iteration moves one and keeps one; a break leaves with one unmoved
fn infinite() -> i32 {
    var sum: i32 = 0
    var i:   i32 = 0
    loop {
        var a = Tok(10)
        if i == 3 {
            break
        }

        var b = Tok(1)
        sum += eat(a)
        i += 1
    }

    return sum
}

fn skipping() -> i32 {
    var sum: i32 = 0
    for var i: i32 = 0; i < 4; ++i {
        var a = Tok(100)
        if i % 2 == 0 {
            continue
        }

        for var k: i32 = 0; k < 2; ++k {
            var c = Tok(1000)
            sum += eat(c)
        }

        sum += eat(a)
    }

    return sum
}

fn main() -> i32 {
    if infinite() != 30 || dropped != 43 {
        return 1
    }

    dropped = 0
    if skipping() != 4200 || dropped != 4400 {
        return 2
    }

    dropped = 0
    {
        var t = last_of(Tok(7), 5)
        if t.id != 7 || dropped != 0 {
            return 3
        }
    }

    return if dropped == 7 => 0 else => 4
}
