class <U> Box {
    pub var v: U

    static fn sz() -> i32 {
        return 4
    }

    eval static fn n() -> usize {
        return 3
    }

    fn own(self) -> i32 {
        return Box::sz()
    }

    fn arr(self) -> i32 {
        var a: [i32; Box::n()]
        return a.size() as i32
    }
}

extend <U> Box<U> {
    fn more(self) -> i32 {
        return Box::sz() + 1
    }
}

extend Box<u8> {
    fn twice(self) -> i32 {
        return Box::sz() * 2
    }
}

class <T> Outer {
    class <V> Gin {
        pub var v: V

        fn Gin(self, v: V) {
            self.v = v
        }

        static fn sz() -> i32 {
            return 8
        }
    }
}

class <T = i32> Dflt {
    static fn sz() -> i32 {
        return 2
    }
}

type <W> BoxOf = Box<W>

fn main() -> i32 {
    var b = Box<i32>()
    var g = Outer<i32>::Gin<i64>(5)
    var a = Box<i32>::sz() + Outer<i32>::Gin<i64>::sz() + BoxOf<u8>::sz()
    var x = b.own() + g.v as i32 + Dflt::sz()                             // 4 + 5 + 2
    return a + x + b.more() + b.arr() + Box<u8>().twice() // 16 + 11 + 5 + 3 + 8
}

// A static call or a construction through a generic record with its list
// written: the instance's. A record whose parameters all have defaults is
// named bare (`Dflt::sz()`, its defaulted instance). Inside a body of the
// record's own its bare name is the current instance, as `Self` is: in the
// class (`own`, and `arr`'s computed length), in `extend <U> Box<U>` and in
// `extend Box<u8>`, where it is Box<u8>.

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 43
