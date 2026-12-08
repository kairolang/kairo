eval if defined!(__linux__) {
    pub struct Statx {
        pub var stx_mask: u32
        pub var stx_mode: u16
        pub var stx_size: u64
    }
}
