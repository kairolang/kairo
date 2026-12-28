// A temporary of a private type where the type's class befriends some of its
// file's scopes and not others. An extension of another type is a friend only
// in the class's own module, an extension of the class itself in any, and so
// are a function and a method of the file. Each reads the temporary beside a
// checked division, as the value of its 'return', with and without a panic.

import std::io::println

struct Bad {
    var n: i32
}

class Own {
    priv class In {
        var n: i32

        fn In(self, n: i32) {
            self.n = n
        }

        fn op finally(self) {
            self.n = -100
        }

        pub fn num(const self) -> i32 {
            return self.n
        }
    }

    pub static fn mk(n: i32) -> In {
        return In(n)
    }

    pub static fn one(n: i32) -> i32 {
        return n
    }
}

module other {
    pub class Away {
        pub var n: i32 = 2
    }

    extend Away {
        pub fn half(const self, k: i32) -> i32 {
            return Own::mk(k).num() / Own::one(self.n)
        }

        pub fn may(const self, k: i32) panic(Bad) -> i32 {
            if k > 90 {
                panic Bad { n: k }
            }

            return Own::mk(k).num() / Own::one(self.n)
        }
    }

    extend Own {
        pub static fn self_half(k: i32) -> i32 {
            return Own::mk(k).num() / Own::one(2)
        }
    }

    pub fn free(k: i32) -> i32 {
        return Own::mk(k).num() / Own::one(2)
    }

    pub class Lib {
        priv class In {
            var n: i32

            fn In(self, n: i32) {
                self.n = n
            }

            fn op finally(self) {
                self.n = -100
            }

            pub fn num(const self) -> i32 {
                return self.n
            }
        }

        pub static fn mk(n: i32) -> In {
            return In(n)
        }
    }

    extend i16 {
        pub fn beside(const self, k: i32) -> i32 {
            return Lib::mk(k).num() / Own::one(2)
        }
    }
}

extend i64 {
    fn outside(const self, k: i32) -> i32 {
        return other::Lib::mk(k).num() / Own::one(2)
    }

    fn inside(const self, k: i32) -> i32 {
        return Own::mk(k).num() / Own::one(2)
    }
}

fn may(k: i32) panic(Bad) -> i32 {
    if k > 90 {
        panic Bad { n: k }
    }

    return Own::mk(k).num() / Own::one(2)
}

fn main() -> i32 {
    var a = other::Away()
    println(f"another module {a.half(4)}")
    println(f"the class itself {Own::self_half(6)}")
    println(f"a function {other::free(8)}")
    println(f"the class in a module {(1 as i64).outside(10)}")
    println(f"the same module {(1 as i64).inside(12)} {(1 as i16).beside(14)}")

    try {
        println(f"with a panic {a.may(16)} {may(18)}")
        println(f"left {a.may(91)}")
    } catch e: Bad {
        println(f"caught {e.n}")
    }

    try {
        println(f"left {may(92)}")
    } catch e: Bad {
        println(f"caught {e.n}")
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      another module 2
// CHECK-NEXT: the class itself 3
// CHECK-NEXT: a function 4
// CHECK-NEXT: the class in a module 5
// CHECK-NEXT: the same module 6 7
// CHECK-NEXT: with a panic 8 9
// CHECK-NEXT: caught 91
// CHECK-NEXT: caught 92
