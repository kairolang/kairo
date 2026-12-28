// C receives a record with constructors, a base or private fields as the struct
// of the same fields, so an `ffi "c"` function returning one draws no C890W.
// REQUIRES: sysroot-x86_64-windows-msvc
// RUN: %kairo %s --target=x86_64-windows-msvc -c -o %t.o 2>&1 | %FileCheck %s --allow-empty --implicit-check-not='{{warning|error}}'

struct Plain {
    var a: i32
    var b: i32
}

struct Built {
    var a: i32

    fn Built(self) {
        self.a = 1
    }
}

class Base {
    pub var a: i32 = 0
}

class Derived derives Base {
    priv var b: i32 = 0
}

ffi "c" fn make_plain() -> Plain {
    return Plain { a: 1, b: 2 }
}

ffi "c" fn make_built() -> Built {
    return Built()
}

ffi "c" fn make_derived() -> Derived {
    return Derived()
}

ffi "c" fn declared() -> Built
ffi "c" fn pair() -> (i32, i32) {
    return (1, 2)
}
