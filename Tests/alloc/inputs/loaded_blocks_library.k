// The library of loaded_library_blocks.k: it allocates and frees with its own
// heap.
ffi "c" fn blocks_make(n: usize) -> unsafe *u8 {
    unsafe {
        return @alloc(size: n, align: 8)
    }
}

ffi "c" fn blocks_free(p: unsafe *u8, n: usize) {
    unsafe {
        @free(size: n, align: 8) p
    }
}

ffi "c" fn blocks_make_page(n: usize) -> unsafe *u8 {
    unsafe {
        return @alloc(size: n, align: 4096)
    }
}

ffi "c" fn blocks_free_page(p: unsafe *u8, n: usize) {
    unsafe {
        @free(size: n, align: 4096) p
    }
}
