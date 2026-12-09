// The freestanding probe of return_shell_x86_64.k (no RUN line).
ffi "c" {
    fn gates_probe()
}

ffi "c" fn efi_main(image: unsafe *void, st: unsafe *void) -> usize {
    unsafe gates_probe()
    return 0
}
