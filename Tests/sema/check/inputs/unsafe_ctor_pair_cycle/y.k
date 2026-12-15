// A safe and an unsafe constructor with the same parameters, in a file on
// an import cycle with the file that calls them.
import std::io::println
import x::*

pub class Box {
    pub var v: i32 = 0
    pub fn Box(self, n: i32) {
        println(f"safe {n}")
        self.v = n
    }

    pub fn Box(self, n: i32) unsafe {
        println(f"unsafe {n}")
        self.v = n + 100
    }
}

pub fn made() -> Box {
    return unsafe Box(base() - 997)
}
