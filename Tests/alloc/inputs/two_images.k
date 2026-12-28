// One source, built as the library a program links and as two it loads.

ffi "c" fn use_heap() {
    var v: [u8]
    for var i: i32 = 0; i < 4096; ++i {
        v.push(1)
    }
}
