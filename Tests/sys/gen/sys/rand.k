/// Random bytes.

import module::error::*

/// Fills `buf` with random bytes.
//@ posix: getentropy(buf)
//@ else:  hand
//@ pair fill
pub fn try_fill(@inout buf: [u8;]) panic(FsError!)

priv fn try_fill_else(@inout buf: [u8;]) panic(FsError!) {
    panic Unsupported { code: 0 }
}
