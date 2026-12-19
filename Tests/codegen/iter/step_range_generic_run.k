// A range in a generic body over a parameter bounded by Step: the loop's
// '==' and '++' are the bound's, so one body steps a user type and char.
// Called with the type argument inferred and written.

struct Tick {
    var n: i32
}

extend Tick {
    pub fn op l++ (self) -> Tick {
        self.n += 2
        return self
    }

    pub fn op == (const self, const o: Tick) -> bool {
        return self.n == o.n
    }
}

fn <T impl Step<T>> count(a: T, b: T, inclusive: bool) -> i32 {
    var n = 0
    if inclusive {
        for _ in a..=b {
            n += 1
        }
    } else {
        for _ in a..b {
            n += 1
        }
    }

    return n
}

fn <T impl Step<T>> count_value(r: Range<T>) -> i32 {
    var n = 0
    for _ in r {
        n += 1
    }

    return n
}

fn main() -> i32 {
    // Tick steps by two: 0, 2, 4 before 6; 0..=6 adds 6
    if count(Tick { n: 0 }, Tick { n: 6 }, false) != 3
        || count<Tick>(Tick { n: 0 }, Tick { n: 6 }, true) != 4 {
        return 1
    }

    if count('a', 'f', false) != 5
        || count<char>('a', 'a', true) != 1
        || count('a', 'a', false) != 0 {
        return 2
    }

    if count_value('x'..='z') != 3 || count_value<Tick>(Tick { n: 2 }..Tick { n: 8 }) != 3 {
        return 3
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
