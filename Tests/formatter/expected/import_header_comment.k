// RUN: %kfmt --stdout %s | diff -u %S/expected/import_header_comment.k -
// RUN: %kfmt --check %S/expected/import_header_comment.k
//
// Section 5: a comment chain that opens the file is its header and stays at
// the top while the imports under it are sorted, even with no blank line
// between it and the first import. A comment directly above a later import
// travels with that import.
ffi "c" import "math.h"

// the helper module
import self::helper
import std::io

fn f() -> i32 {
    return 1
}
