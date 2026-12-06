// One call from each group of os::posix, for every macOS, FreeBSD and
// NetBSD target; the per-target tests beside the OS directories link it.
// No runner for these systems exists here. On one of them it runs and
// exits 0; a nonzero code names the group that failed.
import os::*
fn main() -> i32 {
    // handles, pipes
    var fds: [i32; 2]
    if posix::pipe(unsafe &fds[0]) != 0 {
        return 1
    }

    if posix::fcntl(fds[0], posix::F_SETFD, posix::FD_CLOEXEC) != 0 {
        return 2
    }

    // files: the read end is a FIFO
    var st: posix::Stat
    if posix::fstat(fds[0], unsafe &st) != 0 || (st.st_mode & posix::S_IFMT) != posix::S_IFIFO {
        return 3
    }

    // errno: a closed descriptor
    posix::close(fds[1])
    if posix::close(fds[1]) != -1 || posix::err() != posix::EBADF {
        return 4
    }

    posix::close(fds[0])
    // memory
    var unsafe *page = posix::mmap(
        &null,
        4096,
        posix::PROT_READ | posix::PROT_WRITE,
        posix::MAP_PRIVATE | posix::MAP_ANON,
        -1,
        0,
    )

    if page == posix::map_failed() || posix::munmap(page, 4096) != 0 {
        return 5
    }

    // directories
    var dfd = posix::openat(
        posix::AT_FDCWD,
        ".".c_str(),
        posix::O_RDONLY | posix::O_DIRECTORY | posix::O_CLOEXEC,
        0,
    )

    var unsafe *dir = posix::fdopendir(dfd)
    if dir == &null || posix::readdir(dir) == &null || posix::closedir(dir) != 0 {
        return 6
    }

    // polling
    var kq = posix::kqueue()
    if kq < 0 || posix::close(kq) != 0 {
        return 7
    }

    // time
    var ts: posix::Timespec
    if posix::clock_gettime(posix::CLOCK_MONOTONIC, unsafe &ts) != 0 {
        return 8
    }

    // sockets
    var s = posix::socket(posix::AF_UNIX, posix::SOCK_STREAM, 0)
    if s < 0 || posix::close(s) != 0 {
        return 9
    }

    // processes
    if posix::getpid() <= 0 || posix::kill(posix::getpid(), 0) != 0 {
        return 10
    }

    // threads
    var attr: posix::PthreadAttr
    if posix::pthread_attr_init(unsafe &attr) != 0 || posix::pthread_attr_destroy(unsafe &attr) != 0 {
        return 11
    }

    // signals
    var set: posix::SigSet
    if posix::sigemptyset(unsafe &set) != 0 || posix::sigaddset(unsafe &set, posix::SIGUSR1) != 0 {
        return 12
    }

    if posix::sigprocmask(posix::SIG_BLOCK, unsafe &set, &null) != 0 {
        return 13
    }

    // dynamic loading
    if posix::dlsym(posix::rtld_default(), "getpid".c_str()) == &null {
        return 14
    }

    // terminals and system information
    var ws: posix::Winsize
    posix::ioctl(0, posix::TIOCGWINSZ, unsafe &ws)
    if posix::sysconf(posix::SC_PAGESIZE) <= 0 {
        return 15
    }

    var u: posix::Utsname
    if posix::uname(unsafe &u) != 0 {
        return 16
    }

    return 0
}
