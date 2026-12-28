// std::fs::write reports what the OS does to it after the open: an error at
// close, a write that takes a part of the bytes, and one that takes none.
// std::fs::read reads a file whose metadata the OS refuses. strace makes each
// happen on the file "out".

import std::fs
import std::io
import sys::args

fn main() -> i32 {
    if args::count() == 3 {
        io::println(f"read {(fs::read_to_string("out") ?? "failed").size()}")
        return 0
    }

    if args::count() == 2 {
        io::println(f"plain {fs::write("out", "0123456789".bytes())}")
        return 0
    }

    try {
        fs::try_write("out", "0123456789".bytes())
        io::println("written")
    } catch e: fs::IoError {
        io::println(f"IoError {e.kind == fs::ErrorKind::Other} {e.code}")
    } catch {
        io::println("another error")
    }

    return 0
}

// CLOSE: IoError true 5
// PLAIN: plain false
// SHORT: written
// NONE: IoError true 0
// STAT: read 10

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, host-linux, strace
// RUN: rm -rf %t.d %t.exe && mkdir %t.d && touch %t.d/out
// RUN: %kairo %s -o %t.exe
// RUN: cd %t.d && strace -qq -o /dev/null -P %t.d/out -e inject=close:error=EIO %t.exe | %FileCheck --check-prefix=CLOSE %s
// RUN: cd %t.d && strace -qq -o /dev/null -P %t.d/out -e inject=close:error=EIO %t.exe plain | %FileCheck --check-prefix=PLAIN %s
// The first write is told it took 3 bytes and writes nothing, so the file
// holds what the later writes were given.
// RUN: cd %t.d && strace -qq -o /dev/null -P %t.d/out -e inject=write:retval=3:when=1 %t.exe | %FileCheck --check-prefix=SHORT %s
// RUN: printf 3456789 | cmp - %t.d/out
// RUN: cd %t.d && timeout 60 strace -qq -o /dev/null -P %t.d/out -e inject=write:retval=0 %t.exe | %FileCheck --check-prefix=NONE %s
// A file that may be read but not asked about is read.
// RUN: printf 0123456789 > %t.d/out
// RUN: cd %t.d && strace -qq -o /dev/null -P %t.d/out -e inject=statx,fstat:error=EACCES %t.exe read it | %FileCheck --check-prefix=STAT %s
