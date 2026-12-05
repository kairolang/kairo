ffi "c" import "dev.h"

pub eval O_CREAT_C: i32 = O_CREAT_X!
pub macro o_creat! { O_CREAT_X! }

pub fn here() -> i32 { return o_creat! }
