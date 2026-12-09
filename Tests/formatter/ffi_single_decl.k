// RUN: %kfmt --stdout %s | diff -u %S/expected/ffi_single_decl.k -
// RUN: %kfmt --check %S/expected/ffi_single_decl.k
//
// Rule 10.2: a declaration written with its own `ffi "c"` keeps it on the
// declaration's line, which is the only place it may go. A function with a
// body or without, a struct and a variable, at file scope and in a module:
// `ffi "c"` on a line of its own would not parse. A member of an
// `ffi "c" { }` block keeps the brace between the two.

ffi "c" fn kairo_heap_alloc(size: usize, align: usize) -> unsafe *u8 {
    return  &null
}

ffi "c" fn kairo_heap_set_grow(hook: unsafe fn(usize, unsafe *usize) -> unsafe *u8) -> bool {
    return true;
}

ffi "c" fn kairo_heap_bytes() -> usize

ffi "c" struct HeapStats {
    var used:  usize
    var limit: usize
}

ffi "c" var kairo_heap_ready: i32 = 0

module heap {
    ffi "c" fn kairo_heap_add_region(ptr: unsafe *u8, len: usize) -> bool {
        return true
    }
}

ffi "c" {
    fn kairo_heap_free(ptr: unsafe *u8, size: usize, align: usize)
}
