// In a generic body the last use of a value moves it at an instance whose type
// can be copied. A binder that names the value's payload is a use of it: read
// later, it leaves the use before it a copy.
import std::io::println

enum <T> Holder {
    Some { v: T },
    None,
}

fn <T> eat(h: Holder<T>) -> usize { return 1 }
fn <T> show(const v: T) -> string { return f"{v}" }

@no_inline
fn <T impl Copyable> after_a_call(from: Holder<T>) -> string {
    var h = from
    match h {
        case .Some(const v) {
            eat(h)
            return show(v)
        }
        default { return "none" }
    }
}

class Text {
    pub var s: string

    fn Text(self, const s: string) { self.s = s.copy() }

    fn op as (const self) -> string { return self.s.copy() }
}

extend Text impl Copyable {
    pub fn copy(const self) -> Text { return Text(self.s) }
}

fn main() -> i32 {
    var t: Holder<Text> = Holder<Text>::Some { v: Text("longer than a string keeps in place") }
    println(f"[{after_a_call(t)}]")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -O0 -o %t.exe --cache-dir %t.d/o0
// RUN: %t.exe | %FileCheck %s --check-prefix=RUN
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -o %t.exe --cache-dir %t.d/o2
// RUN: %t.exe | %FileCheck %s --check-prefix=RUN
//      RUN: [longer than a string keeps in place]
