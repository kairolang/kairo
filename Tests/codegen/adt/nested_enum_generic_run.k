// A payload enum nested in a generic class, returned from a method, in a
// program with no enum at file scope.
class <T> Box {
    var t: T
    enum E {
        A { x: i32 }
        B
    }

    fn get(self) -> Self::E {
        return Self::E::A { x: 3 }
    }
}

fn main() -> i32 {
    var b = Box<i32> { t: 1 }
    return match b.get() {
        case .A(var x) => x - 3
        case .B => 1
    }
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
