// One call from each group of os::posix, for every macOS, FreeBSD and
// NetBSD target; the per-target tests beside the OS directories link it.
// No runner for these systems exists here. On one of them it runs and
// exits 0; a nonzero code names the group that failed.
eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    import os::posix::confname as posix_confname
    import os::posix::errno as posix_errno
    import os::posix::fcntl as posix_fcntl
    import os::posix::libc as posix_libc
    import os::posix::misc as posix_misc
    import os::posix::socket as posix_socket
    import os::posix::types as posix_types
}
fn main() -> i32 {
    // handles, pipes
    var fds: [i32; 2]
    if unsafe posix_libc::pipe(unsafe &fds[0]) != 0 {
        return 1
    }

    if posix_libc::fcntl(fds[0], posix_fcntl::F_SETFD, posix_fcntl::FD_CLOEXEC) != 0 {
        return 2
    }

    // files: the read end is a FIFO
    var st: posix_types::Stat
    if unsafe posix_libc::fstat(fds[0], unsafe &st) != 0 || (st.st_mode & posix_misc::S_IFMT) != posix_misc::S_IFIFO {
        return 3
    }

    // errno: a closed descriptor
    posix_libc::close(fds[1])
    if posix_libc::close(fds[1]) != -1 || posix_libc::err() != posix_errno::EBADF {
        return 4
    }

    posix_libc::close(fds[0])
    // memory
    var unsafe *page = unsafe posix_libc::mmap(
        &null,
        4096,
        posix_misc::PROT_READ | posix_misc::PROT_WRITE,
        posix_misc::MAP_PRIVATE | posix_misc::MAP_ANON,
        -1,
        0,
    )

    if page == unsafe posix_libc::map_failed() || unsafe posix_libc::munmap(page, 4096) != 0 {
        return 5
    }

    // directories
    var dfd = unsafe posix_libc::openat(
        posix_fcntl::AT_FDCWD,
        ".".c_str(),
        posix_fcntl::O_RDONLY | posix_fcntl::O_DIRECTORY | posix_fcntl::O_CLOEXEC,
        0,
    )

    var unsafe *dir = unsafe posix_libc::fdopendir(dfd)
    if dir == &null || unsafe posix_libc::readdir(dir) == &null || unsafe posix_libc::closedir(dir) != 0 {
        return 6
    }

    // polling
    var pf: posix_types::PollFd
    if unsafe posix_libc::poll(unsafe &pf, 0, 0) != 0 {
        return 7
    }

    // time
    var ts: posix_types::Timespec
    if unsafe posix_libc::clock_gettime(posix_misc::CLOCK_MONOTONIC, unsafe &ts) != 0 {
        return 8
    }

    // sockets
    var s = posix_libc::socket(posix_socket::AF_UNIX, posix_misc::SOCK_STREAM, 0)
    if s < 0 || posix_libc::close(s) != 0 {
        return 9
    }

    // processes
    if posix_libc::getpid() <= 0 || posix_libc::kill(posix_libc::getpid(), 0) != 0 {
        return 10
    }

    // threads
    var attr: posix_types::PthreadAttr
    if unsafe posix_libc::pthread_attr_init(unsafe &attr) != 0 || unsafe posix_libc::pthread_attr_destroy(unsafe &attr) != 0 {
        return 11
    }

    // signals
    var set: posix_types::SigSet
    if unsafe posix_libc::sigemptyset(unsafe &set) != 0 || unsafe posix_libc::sigaddset(unsafe &set, posix_misc::SIGUSR1) != 0 {
        return 12
    }

    if unsafe posix_libc::sigprocmask(posix_misc::SIG_BLOCK, unsafe &set, &null) != 0 {
        return 13
    }

    // dynamic loading
    if unsafe posix_libc::dlsym(unsafe posix_libc::rtld_default(), "getpid".c_str()) == &null {
        return 14
    }

    // terminals and system information
    var ws: posix_types::Winsize
    unsafe posix_libc::ioctl(0, posix_misc::TIOCGWINSZ, unsafe &ws)
    if posix_libc::sysconf(posix_confname::SC_PAGESIZE) <= 0 {
        return 15
    }

    var u: posix_types::Utsname
    if unsafe posix_libc::uname(unsafe &u) != 0 {
        return 16
    }

    return 0
}
