// A literal in a construction passed by name, or in a braced initializer
// passed to a call, takes the parameter's type.

class <T> Box {
    pub var v: T
    pub fn Box(self, v: T) {
        self.v = v
    }
}

struct <T> Pair {
    pub var v: T
}

class Sink {
    pub fn Sink(self) { }
    pub fn take(self, b: Box<i64>) -> i64 {
        return b.v
    }
}

class Holder {
    pub var v: i64
    pub fn Holder(self, b: Box<i64>) {
        self.v = b.v
    }
}

fn unbox(b: Box<i64>) -> i64 {
    return b.v
}

fn second(n: i64, b: Box<u8>) -> i64 {
    return n + b.v as i64
}

fn unpair(p: Pair<i64>) -> i64 {
    return p.v
}

fn main() -> i32 {
    var s        = Sink()
    var sum: i64 = unbox(b: Box(1))
    sum += s.take(b: Box(2))
    sum += Holder(b: Box(3)).v
    sum += second(b: Box(200), n: 4)
    sum += unpair(Pair { v: 5 })
    sum += unpair(p: Pair { v: 6 })
    return (sum - 221) as i32
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
