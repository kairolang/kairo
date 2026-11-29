// RUN: %kfmt --stdout %s | diff -u %S/expected/eval_macro_init.k -
// RUN: %kfmt --check %S/expected/eval_macro_init.k
//
// A declaration whose initializer is a use of a macro this file does not
// define has no initializer in the tree; its `= NAME!` is still code and
// stays as written.

eval if defined!(HEAP_SIZE) {
    priv eval HEAP_BYTES: usize = HEAP_SIZE!
} else {
    priv eval HEAP_BYTES: usize = 65536
}

pub eval PAGE: usize = PAGE_SIZE!
