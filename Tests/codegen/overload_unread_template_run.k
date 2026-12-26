// Calls that select a plain C++ function beside a template Kairo cannot call,
// where C++ calls the same function: no error, and the same result as the call
// written in the header (overload_unread_template.k has the calls refused).
//
//   - the plain function takes an argument better and none worse
//   - the argument converted to the plain function's parameter type
//   - T has no such member, so C++ drops the template
//   - an argument does not convert to the template's parameter
//   - a condition on a parameter's value, which C++ cannot decide
//   - a move-only variable, which the plain function borrows
//   - `&n` for an `int &`, a string literal, and a Kairo class, each beside a
//     template whose condition is false for it
//
// Each failing check returns its number.

ffi "c++" import "./overload_unread_template.hh"

class Named derives Base {
    fn Named(self) { }
    fn len(const self) -> i32 { return 1 }
}

fn main() -> i32 {
    var h: i16 = 1
    var q: i64 = 1
    if plain(h, q) != cxx_plain(h, q) { return 1 }
    if pick(h as i64, h) != cxx_pick_converted(h) { return 2 }
    if gone(h, h) != cxx_gone(h) { return 3 }
    if noconv(h, h) != cxx_noconv(h) { return 4 }
    if Obj().at(h as i64, h) != 2 { return 5 }
    if Obj(h as i64, h).by != 2 { return 6 }
    if value(h, h) != cxx_value(h) { return 7 }
    var m = MoveOnly()
    if borrow(m, h, h) != cxx_borrow(&m, h) { return 8 }
    var n: i32 = 3
    if inout(&n, h, h) != cxx_inout(&n, h) { return 9 }
    if text("ab", h, h) != cxx_text(h) { return 10 }
    var k = Named()
    if member(k, h, h) != cxx_member(h) { return 11 }
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe && %t.exe
