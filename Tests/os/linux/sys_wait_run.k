// Polling, futex, time and random through os::linux on the host:
// each check returns its own exit code, and each group has an error path.

eval if defined!(__linux__) {
    import os::linux::misc as linux_misc
    import os::linux::sys as linux_sys
    import os::linux::types as linux_types
}
eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    import os::posix::errno as posix_errno
    import os::posix::misc as posix_misc
    import os::posix::types as posix_types
}
fn eq(a: isize, e: i32) -> bool { return a == -(e as isize) }

fn polling() -> i32 {
    var ep = unsafe linux_sys::epoll_create1(linux_misc::EPOLL_CLOEXEC) as i32
    if ep < 0 { return 10 }
    var ev = unsafe linux_sys::eventfd2(0, linux_misc::EFD_CLOEXEC | linux_misc::EFD_NONBLOCK) as i32
    if ev < 0 { return 11 }
    var e: linux_types::EpollEvent
    e.events = linux_misc::EPOLLIN
    unsafe linux_types::epoll_set_data_u64(unsafe &e, 7)
    if unsafe linux_sys::epoll_ctl(ep, linux_misc::EPOLL_CTL_ADD, ev, unsafe &e) != 0 { return 12 }
    if !eq(unsafe linux_sys::epoll_ctl(ep, linux_misc::EPOLL_CTL_ADD, -1, unsafe &e), posix_errno::EBADF) { return 13 }
    var one: u64 = 1
    if unsafe linux_sys::write(ev, unsafe &one, 8) != 8 { return 14 }
    var out: [linux_types::EpollEvent; 4]
    if unsafe linux_sys::epoll_pwait(ep, unsafe &out[0], 4, 0, &null) != 1 { return 15 }
    if unsafe linux_types::epoll_data_u64(unsafe &out[0]) != 7 { return 16 }
    var zero: linux_types::KernelTimespec
    var w2 = unsafe linux_sys::epoll_pwait2(ep, unsafe &out[0], 4, unsafe &zero, &null)
    if w2 != 1 && !eq(w2, posix_errno::ENOSYS) { return 17 }

    var tf = unsafe linux_sys::timerfd_create(posix_misc::CLOCK_MONOTONIC, linux_misc::TFD_CLOEXEC) as i32
    if tf < 0 { return 18 }
    var its: linux_types::KernelItimerspec
    its.it_value.tv_nsec = 1000000
    if unsafe linux_sys::timerfd_settime(tf, 0, unsafe &its, &null) != 0 { return 19 }
    var cur: linux_types::KernelItimerspec
    if unsafe linux_sys::timerfd_gettime(tf, unsafe &cur) != 0 { return 20 }
    var pfd: posix_types::PollFd
    pfd.fd = tf
    pfd.events = posix_misc::POLLIN
    var limit: linux_types::KernelTimespec
    limit.tv_sec = 2
    if unsafe linux_sys::ppoll(unsafe &pfd, 1, unsafe &limit, &null) != 1 { return 21 }
    if (pfd.revents & posix_misc::POLLIN) == 0 { return 22 }
    unsafe linux_sys::close(tf)
    unsafe linux_sys::close(ev)
    unsafe linux_sys::close(ep)
    return 0
}

fn futexes() -> i32 {
    var word: u32 = 5
    if !eq(unsafe linux_sys::futex_wait(unsafe &word, 6, &null), posix_errno::EAGAIN) { return 30 }
    var brief: linux_types::KernelTimespec
    brief.tv_nsec = 1000000
    if !eq(unsafe linux_sys::futex_wait(unsafe &word, 5, unsafe &brief), posix_errno::ETIMEDOUT) { return 31 }
    if unsafe linux_sys::futex_wake(unsafe &word, 1) != 0 { return 32 }
    var now: linux_types::KernelTimespec
    if unsafe linux_sys::clock_gettime(posix_misc::CLOCK_MONOTONIC, unsafe &now) != 0 { return 33 }
    now.tv_nsec = now.tv_nsec + 1000000
    if now.tv_nsec >= 1000000000 {
        now.tv_sec = now.tv_sec + 1
        now.tv_nsec = now.tv_nsec - 1000000000
    }
    if !eq(unsafe linux_sys::futex_wait_bitset(unsafe &word, 5, unsafe &now), posix_errno::ETIMEDOUT) { return 34 }
    if !eq(unsafe linux_sys::futex(unsafe &word, 1234, 0, &null, &null, 0), posix_errno::ENOSYS) { return 35 }
    return 0
}

fn time() -> i32 {
    var a: linux_types::KernelTimespec
    var b: linux_types::KernelTimespec
    if unsafe linux_sys::clock_gettime(posix_misc::CLOCK_MONOTONIC, unsafe &a) != 0 { return 40 }
    var res: linux_types::KernelTimespec
    if unsafe linux_sys::clock_getres(posix_misc::CLOCK_MONOTONIC, unsafe &res) != 0 { return 41 }
    if res.tv_sec != 0 || res.tv_nsec <= 0 { return 42 }
    var nap: linux_types::KernelTimespec
    nap.tv_nsec = 2000000
    if unsafe linux_sys::clock_nanosleep(posix_misc::CLOCK_MONOTONIC, 0, unsafe &nap, &null) != 0 { return 43 }
    if unsafe linux_sys::clock_gettime(posix_misc::CLOCK_MONOTONIC, unsafe &b) != 0 { return 44 }
    var dt = (b.tv_sec - a.tv_sec) * 1000000000 + (b.tv_nsec - a.tv_nsec)
    if dt < 2000000 { return 45 }
    if !eq(unsafe linux_sys::clock_gettime(9999, unsafe &a), posix_errno::EINVAL) { return 46 }
    return 0
}

fn random() -> i32 {
    var buf: [u8; 32]
    if unsafe linux_sys::getrandom(unsafe &buf[0], 32, 0) != 32 { return 50 }
    if unsafe linux_sys::getrandom(unsafe &buf[0], 32, linux_misc::GRND_NONBLOCK) != 32 { return 51 }
    if !eq(unsafe linux_sys::getrandom(unsafe &buf[0], 32, 0xffff0000), posix_errno::EINVAL) { return 52 }
    return 0
}

fn main() -> i32 {
    var r = polling()
    if r != 0 { return r }
    r = futexes()
    if r != 0 { return r }
    r = time()
    if r != 0 { return r }
    return random()
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: host-linux, host-x86_64
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
