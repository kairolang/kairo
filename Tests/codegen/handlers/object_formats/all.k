// Compiled on its own by probe.k: the three handlers.

@handler(crash)
fn on_crash(msg: *const u8, len: usize, code: i32) -> ! {
    while true {}
}

@handler(signal)
fn on_signal(msg: *const u8, len: usize, signal: i32) -> ! {
    while true {}
}

@handler(oom)
fn on_oom(size: usize, align: usize) -> bool {
    return false
}
