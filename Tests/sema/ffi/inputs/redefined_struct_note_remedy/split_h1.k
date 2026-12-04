// imports h1.h only; redefined_struct_note_remedy.k imports h2.h itself

ffi "c++" import "h1.h"

pub fn from_h1() -> i32 {
    return f1()
}
