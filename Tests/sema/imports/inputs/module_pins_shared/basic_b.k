module clang::basic

// A file of the module imports its own path and gets the other files.
import clang::basic

pub fn from_b() -> i32 { return basic::from_a() + 38 }

pub class Span {
    pub var len: i32 = 2
}
