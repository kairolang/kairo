// In a generic body the last use of a value moves it at an instance whose type
// can be copied. A binder that names the value's payload is a use of it: read
// later, it leaves the use before it a copy.
import std::io::println
ffi "c++" import "string"

enum <T> Holder {
    Some { v: T },
    None,
}

interface Counted {
    fn count(const self) -> usize
}

extend cxx::std::string impl Counted {
    pub fn count(const self) -> usize { return self.size() }
}

fn <T> eat(h: Holder<T>) -> usize { return 1 }

@no_inline
fn <T impl Counted> after_a_call(from: Holder<T>) -> usize {
    var h = from
    match h {
        case .Some(const v) {
            eat(h)
            return v.count()
        }
        default { return 0 }
    }
}

fn main() -> i32 {
    var s                           = cxx::std::string("longer than a string keeps in place")
    var t: Holder<cxx::std::string> = Holder<cxx::std::string>::Some { v: s }
    println(f"{after_a_call(t)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -O0 -o %t.exe --cache-dir %t.d/o0
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -o %t.exe --cache-dir %t.d/o2
// RUN: %t.exe | %FileCheck %s --check-prefix=OUT
// OUT: 35
