// The @handler(crash) of handler_own_entry.k's second program (no RUN line).

@handler(crash)
fn on_crash(msg: *const u8, len: usize, code: i32) -> ! {
    while true {}
}
