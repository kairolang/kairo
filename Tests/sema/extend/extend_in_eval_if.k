// An `extend` in the taken branch of a file-scope `eval if` adds its
// methods, static and instance, for the rest of the file, the `else eval
// if` form included. The untaken branch's `extend` adds nothing.

struct M {
    var a: i32
}

eval if 1 == 1 {
    extend M {
        static fn make(x: i32) -> M {
            return M{a: x}
        }
    }
}

eval if 1 == 2 {
    extend M {
        fn get(self) -> i32 {
            return 0
        }
    }
} else eval if 2 == 2 {
    extend M {
        fn get(self) -> i32 {
            return self.a
        }
    }
}

fn main() -> i32 {
    var m = M::make(7)
    return m.get() - 7
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe 2>&1 | %FileCheck %s --allow-empty --implicit-check-not="error ["
// RUN: %t.exe
