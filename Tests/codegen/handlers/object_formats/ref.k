// Compiled on its own by probe.k: calls the handler and does not define it.

ffi "c" fn kairo_crash_handler()

fn call() {
    unsafe {
        kairo_crash_handler()
    }
}
