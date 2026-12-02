// The test flips each import between "c" and "c++".
ffi "c" import "stdlib.h"
ffi "c" import "mine.h"

pub fn seven() -> i32 {
    return 7
}
