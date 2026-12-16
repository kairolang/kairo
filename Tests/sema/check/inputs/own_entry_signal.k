// The @signal_handler of handler_own_entry.k's third program (no RUN line).

@signal_handler
fn on_signal(msg: *const u8, len: usize, sig: i32) -> ! {
    while true {}
}
