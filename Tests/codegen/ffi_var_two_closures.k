// A C variable both <cstdio> and <string> reach (glibc's `extern FILE
// *stdout`) is one entity, not an overload set of two. Read as a value it
// reaches codegen as that entity, not as an "unpromoted overload set".

ffi "c++" import "cstdio"
ffi "c++" import "string"

fn main() -> i32 {
    cxx::std::fflush(stdout)
    return 7
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: host-linux
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 7
