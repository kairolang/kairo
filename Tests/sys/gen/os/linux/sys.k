eval if defined!(__linux__) {
    import os::posix::types::*
    import self::types::*

    pub fn read(fd: i32, buf: unsafe *void, count: usize) unsafe -> isize
    pub fn close(fd: i32) unsafe -> isize
    pub fn statx(dirfd: i32, path: unsafe *const u8, flags: i32, mask: u32, buf: unsafe *Statx) unsafe -> isize
    pub fn newfstatat(dirfd: i32, path: unsafe *const u8, buf: unsafe *Stat, flags: i32) unsafe -> isize
}
