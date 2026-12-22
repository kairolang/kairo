// A payload enum is written inside the record that holds it, so it needs the
// niche helpers even when the program declares no enum at file scope: nested
// in a class, in a class within a struct, and in a class local to a function.
class Box {
    enum E {
        A { x: i32 }
        B
    }

    fn get(self) -> Self::E {
        return Self::E::A { x: 3 }
    }
}

struct Outer {
    var x: i32
    class Inner {
        enum E {
            A { x: i32 }
            B
        }
    }
}

fn read(e: Outer::Inner::E) -> i32 = match e {
    case .A(var x) => x
    case .B => 0
}

fn main() -> i32 {
    class Local {
        enum E {
            A { x: i32 }
            B
        }
    }

    var b = Box()
    var got = match b.get() {
        case .A(var x) => x
        case .B => 0
    }

    var deep = read(Outer::Inner::E::A { x: 4 })
    var near = match Local::E::A { x: 5 } {
        case .A(var x) => x
        case .B => 0
    }

    return got + deep + near - 12
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
