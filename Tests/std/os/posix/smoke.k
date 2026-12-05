// One call from each group of std::os::posix, for every macOS, FreeBSD and
// NetBSD target; the per-target tests beside the OS directories link it.
// No runner for these systems exists here. On one of them it runs and
// exits 0; a nonzero code names the group that failed.
import std::os::posix::libc as p

fn main() -> i32 {
    // handles, pipes
    var fds: [i32; 2]
    if p::pipe(unsafe &fds[0]) != 0 {
        return 1
    }

    if p::fcntl(fds[0], p::F_SETFD, p::FD_CLOEXEC) != 0 {
        return 2
    }

    // files: the read end is a FIFO
    var st: p::Stat
    if p::fstat(fds[0], unsafe &st) != 0 || (st.st_mode & p::S_IFMT) != p::S_IFIFO {
        return 3
    }

    // errno: a closed descriptor
    p::close(fds[1])
    if p::close(fds[1]) != -1 || p::err() != p::EBADF {
        return 4
    }

    p::close(fds[0])
    // memory
    var unsafe *page = p::mmap(
        &null,
        4096,
        p::PROT_READ | p::PROT_WRITE,
        p::MAP_PRIVATE | p::MAP_ANON,
        -1,
        0,
    )

    if page == p::map_failed() || p::munmap(page, 4096) != 0 {
        return 5
    }

    // directories
    var dfd = p::openat(
        p::AT_FDCWD,
        ".".c_str(),
        p::O_RDONLY | p::O_DIRECTORY | p::O_CLOEXEC,
        0,
    )

    var unsafe *dir = p::fdopendir(dfd)
    if dir == &null || p::readdir(dir) == &null || p::closedir(dir) != 0 {
        return 6
    }

    // polling
    var kq = p::kqueue()
    if kq < 0 || p::close(kq) != 0 {
        return 7
    }

    // time
    var ts: p::Timespec
    if p::clock_gettime(p::CLOCK_MONOTONIC, unsafe &ts) != 0 {
        return 8
    }

    // sockets
    var s = p::socket(p::AF_UNIX, p::SOCK_STREAM, 0)
    if s < 0 || p::close(s) != 0 {
        return 9
    }

    // processes
    if p::getpid() <= 0 || p::kill(p::getpid(), 0) != 0 {
        return 10
    }

    // threads
    var attr: p::PthreadAttr
    if p::pthread_attr_init(unsafe &attr) != 0 || p::pthread_attr_destroy(unsafe &attr) != 0 {
        return 11
    }

    // signals
    var set: p::SigSet
    if p::sigemptyset(unsafe &set) != 0 || p::sigaddset(unsafe &set, p::SIGUSR1) != 0 {
        return 12
    }

    if p::sigprocmask(p::SIG_BLOCK, unsafe &set, &null) != 0 {
        return 13
    }

    // dynamic loading
    if p::dlsym(p::rtld_default(), "getpid".c_str()) == &null {
        return 14
    }

    // terminals and system information
    var ws: p::Winsize
    p::ioctl(0, p::TIOCGWINSZ, unsafe &ws)
    if p::sysconf(p::SC_PAGESIZE) <= 0 {
        return 15
    }

    var u: p::Utsname
    if p::uname(unsafe &u) != 0 {
        return 16
    }

    return 0
}
