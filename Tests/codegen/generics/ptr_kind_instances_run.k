// `V<*P>` and `V<unsafe *P>` are two Kairo types over one backend class:
// both instances work side by side, and an extension of one pointer kind
// applies to that kind only, so members with different names in a block
// of each kind both run.

struct P { var a: i32 }

class <T> V {
    var t: T

    fn V(self, t: T) { self.t = t }

    fn get(self) -> T { return self.t }
}

extend <X> V<unsafe *X> { fn raw_kind(self) -> i32 { return 1 } }
extend <X> V<*X> { fn safe_kind(self) -> i32 { return 2 } }

fn main() -> i32 {
    var p = P{a: 5}
    var a = V<*P>(&p)
    var b = V<unsafe *P>(unsafe &p)
    if a.get()->a + b.get()->a != 10 {
        return 1
    }

    if a.safe_kind() * 10 + b.raw_kind() != 21 {
        return 2
    }

    return 0
}

// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
