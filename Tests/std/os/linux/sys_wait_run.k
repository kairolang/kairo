// Polling, futex, time and random through std::os::linux::sys on the host:
// each check returns its own exit code, and each group has an error path.

import std::os::linux::sys as k

fn eq(a: isize, e: i32) -> bool { return a == -(e as isize) }

fn polling() -> i32 {
    var ep = k::epoll_create1(k::EPOLL_CLOEXEC) as i32
    if ep < 0 { return 10 }
    var ev = k::eventfd2(0, k::EFD_CLOEXEC | k::EFD_NONBLOCK) as i32
    if ev < 0 { return 11 }
    var e: k::EpollEvent
    e.events = k::EPOLLIN
    k::epoll_set_data_u64(unsafe &e, 7)
    if k::epoll_ctl(ep, k::EPOLL_CTL_ADD, ev, unsafe &e) != 0 { return 12 }
    if !eq(k::epoll_ctl(ep, k::EPOLL_CTL_ADD, -1, unsafe &e), k::EBADF) { return 13 }
    var one: u64 = 1
    if k::write(ev, unsafe &one, 8) != 8 { return 14 }
    var out: [k::EpollEvent; 4]
    if k::epoll_pwait(ep, unsafe &out[0], 4, 0, &null) != 1 { return 15 }
    if k::epoll_data_u64(unsafe &out[0]) != 7 { return 16 }
    var zero: k::KernelTimespec
    var w2 = k::epoll_pwait2(ep, unsafe &out[0], 4, unsafe &zero, &null)
    if w2 != 1 && !eq(w2, k::ENOSYS) { return 17 }

    var tf = k::timerfd_create(k::CLOCK_MONOTONIC, k::TFD_CLOEXEC) as i32
    if tf < 0 { return 18 }
    var its: k::KernelItimerspec
    its.it_value.tv_nsec = 1000000
    if k::timerfd_settime(tf, 0, unsafe &its, &null) != 0 { return 19 }
    var cur: k::KernelItimerspec
    if k::timerfd_gettime(tf, unsafe &cur) != 0 { return 20 }
    var pfd: k::PollFd
    pfd.fd = tf
    pfd.events = k::POLLIN
    var limit: k::KernelTimespec
    limit.tv_sec = 2
    if k::ppoll(unsafe &pfd, 1, unsafe &limit, &null) != 1 { return 21 }
    if (pfd.revents & k::POLLIN) == 0 { return 22 }
    k::close(tf)
    k::close(ev)
    k::close(ep)
    return 0
}

fn futexes() -> i32 {
    var word: u32 = 5
    if !eq(k::futex_wait(unsafe &word, 6, &null), k::EAGAIN) { return 30 }
    var brief: k::KernelTimespec
    brief.tv_nsec = 1000000
    if !eq(k::futex_wait(unsafe &word, 5, unsafe &brief), k::ETIMEDOUT) { return 31 }
    if k::futex_wake(unsafe &word, 1) != 0 { return 32 }
    var now: k::KernelTimespec
    if k::clock_gettime(k::CLOCK_MONOTONIC, unsafe &now) != 0 { return 33 }
    now.tv_nsec = now.tv_nsec + 1000000
    if now.tv_nsec >= 1000000000 {
        now.tv_sec = now.tv_sec + 1
        now.tv_nsec = now.tv_nsec - 1000000000
    }
    if !eq(k::futex_wait_bitset(unsafe &word, 5, unsafe &now), k::ETIMEDOUT) { return 34 }
    if !eq(k::futex(unsafe &word, 1234, 0, &null, &null, 0), k::ENOSYS) { return 35 }
    return 0
}

fn time() -> i32 {
    var a: k::KernelTimespec
    var b: k::KernelTimespec
    if k::clock_gettime(k::CLOCK_MONOTONIC, unsafe &a) != 0 { return 40 }
    var res: k::KernelTimespec
    if k::clock_getres(k::CLOCK_MONOTONIC, unsafe &res) != 0 { return 41 }
    if res.tv_sec != 0 || res.tv_nsec <= 0 { return 42 }
    var nap: k::KernelTimespec
    nap.tv_nsec = 2000000
    if k::clock_nanosleep(k::CLOCK_MONOTONIC, 0, unsafe &nap, &null) != 0 { return 43 }
    if k::clock_gettime(k::CLOCK_MONOTONIC, unsafe &b) != 0 { return 44 }
    var dt = (b.tv_sec - a.tv_sec) * 1000000000 + (b.tv_nsec - a.tv_nsec)
    if dt < 2000000 { return 45 }
    if !eq(k::clock_gettime(9999, unsafe &a), k::EINVAL) { return 46 }
    return 0
}

fn random() -> i32 {
    var buf: [u8; 32]
    if k::getrandom(unsafe &buf[0], 32, 0) != 32 { return 50 }
    if k::getrandom(unsafe &buf[0], 32, k::GRND_NONBLOCK) != 32 { return 51 }
    if !eq(k::getrandom(unsafe &buf[0], 32, 0xffff0000), k::EINVAL) { return 52 }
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
