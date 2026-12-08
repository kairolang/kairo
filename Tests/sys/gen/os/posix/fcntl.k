eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    pub eval AT_FDCWD: i32 = -100
    pub eval INT_MAX: i32 = 0x7fffffff
    pub eval O_RDONLY: i32 = 0
    pub eval O_WRONLY: i32 = 1
    pub eval O_RDWR: i32 = 2
    pub eval O_CREAT: i32 = 0o100
    pub eval O_EXCL: i32 = 0o200
    pub eval O_TRUNC: i32 = 0o1000
    pub eval O_APPEND: i32 = 0o2000
    pub eval S_IFMT: u32 = 0o170000
    pub eval S_IFDIR: u32 = 0o040000
    pub eval S_IFREG: u32 = 0o100000
    pub eval S_IFLNK: u32 = 0o120000
}
