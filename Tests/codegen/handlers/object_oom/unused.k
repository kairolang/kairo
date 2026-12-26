// Compiled on its own by main.k, into an archive member no link pulls in.

import builtin::base::alloc::*

ffi "c" {
    pub fn lib_make() -> i32 {
        var *p = @create i32(41)
        var r  = *p
        @destroy p
        return r
    }
}
