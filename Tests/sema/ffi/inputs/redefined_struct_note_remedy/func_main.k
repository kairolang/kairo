// f1.h and f2.h both define the function `g`: the note under clang's
// redefinition talks about any C/C++ entity, not only types

ffi "c++" import "f1.h"
ffi "c++" import "f2.h"

fn main() -> i32 {
    return 0
}
