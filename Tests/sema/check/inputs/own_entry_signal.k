// The @handler(signal) of handler_own_entry.k's third program (no RUN line).

@handler(signal)
fn on_signal(msg: *const u8, len: usize, sig: i32) -> ! {
    while true {}
}
