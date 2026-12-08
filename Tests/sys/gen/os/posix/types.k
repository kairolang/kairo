eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    pub struct Stat {
        pub var st_mode: u32
        pub var st_size: i64
    }
}
