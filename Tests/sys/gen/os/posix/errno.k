eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    pub eval EPERM: i32 = 1
    pub eval ENOENT: i32 = 2
    pub eval EINTR: i32 = 4
    pub eval EBADF: i32 = 9
    pub eval EAGAIN: i32 = 11
    pub eval EACCES: i32 = 13
    pub eval EEXIST: i32 = 17
    pub eval ENOTDIR: i32 = 20
}
