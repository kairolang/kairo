// imports only b.h, whose own reading declares my_bool
ffi "c" import "b.h"

pub fn f1_b() -> i32 {
    var x: my_bool = 1
    return x + b_val()
}
