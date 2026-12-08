eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    import self::types::*

    pub fn err() -> i32
    pub fn set_err(e: i32)
    pub fn read(fd: i32, buf: unsafe *void, len: usize) unsafe -> isize
    pub fn close(fd: i32) -> i32
    pub fn stat(path: unsafe *const u8, buf: unsafe *Stat) unsafe -> i32
    pub fn getenv(name: unsafe *const u8) unsafe -> unsafe *u8
    pub fn isatty(fd: i32) -> i32
    pub fn getpagesize() -> i32
    pub fn getentropy(buf: unsafe *void, len: usize) unsafe -> i32
}
