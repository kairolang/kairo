// Polling, futex, time and random through os::linux on the host:
// each check returns its own exit code, and each group has an error path.

import os::*
fn eq(a: isize, e: i32) -> bool { return a == -(e as isize) }

fn polling() -> i32 {
    var ep = linux::epoll_create1(linux::EPOLL_CLOEXEC) as i32
    if ep < 0 { return 10 }
    var ev = linux::eventfd2(0, linux::EFD_CLOEXEC | linux::EFD_NONBLOCK) as i32
    if ev < 0 { return 11 }
    var e: linux::EpollEvent
    e.events = linux::EPOLLIN
    linux::epoll_set_data_u64(unsafe &e, 7)
    if linux::epoll_ctl(ep, linux::EPOLL_CTL_ADD, ev, unsafe &e) != 0 { return 12 }
    if !eq(linux::epoll_ctl(ep, linux::EPOLL_CTL_ADD, -1, unsafe &e), linux::EBADF) { return 13 }
    var one: u64 = 1
    if linux::write(ev, unsafe &one, 8) != 8 { return 14 }
    var out: [linux::EpollEvent; 4]
    if linux::epoll_pwait(ep, unsafe &out[0], 4, 0, &null) != 1 { return 15 }
    if linux::epoll_data_u64(unsafe &out[0]) != 7 { return 16 }
    var zero: linux::KernelTimespec
    var w2 = linux::epoll_pwait2(ep, unsafe &out[0], 4, unsafe &zero, &null)
    if w2 != 1 && !eq(w2, linux::ENOSYS) { return 17 }

    var tf = linux::timerfd_create(linux::CLOCK_MONOTONIC, linux::TFD_CLOEXEC) as i32
    if tf < 0 { return 18 }
    var its: linux::KernelItimerspec
    its.it_value.tv_nsec = 1000000
    if linux::timerfd_settime(tf, 0, unsafe &its, &null) != 0 { return 19 }
    var cur: linux::KernelItimerspec
    if linux::timerfd_gettime(tf, unsafe &cur) != 0 { return 20 }
    var pfd: linux::PollFd
    pfd.fd = tf
    pfd.events = linux::POLLIN
    var limit: linux::KernelTimespec
    limit.tv_sec = 2
    if linux::ppoll(unsafe &pfd, 1, unsafe &limit, &null) != 1 { return 21 }
    if (pfd.revents & linux::POLLIN) == 0 { return 22 }
    linux::close(tf)
    linux::close(ev)
    linux::close(ep)
    return 0
}

fn futexes() -> i32 {
    var word: u32 = 5
    if !eq(linux::futex_wait(unsafe &word, 6, &null), linux::EAGAIN) { return 30 }
    var brief: linux::KernelTimespec
    brief.tv_nsec = 1000000
    if !eq(linux::futex_wait(unsafe &word, 5, unsafe &brief), linux::ETIMEDOUT) { return 31 }
    if linux::futex_wake(unsafe &word, 1) != 0 { return 32 }
    var now: linux::KernelTimespec
    if linux::clock_gettime(linux::CLOCK_MONOTONIC, unsafe &now) != 0 { return 33 }
    now.tv_nsec = now.tv_nsec + 1000000
    if now.tv_nsec >= 1000000000 {
        now.tv_sec = now.tv_sec + 1
        now.tv_nsec = now.tv_nsec - 1000000000
    }
    if !eq(linux::futex_wait_bitset(unsafe &word, 5, unsafe &now), linux::ETIMEDOUT) { return 34 }
    if !eq(linux::futex(unsafe &word, 1234, 0, &null, &null, 0), linux::ENOSYS) { return 35 }
    return 0
}

fn time() -> i32 {
    var a: linux::KernelTimespec
    var b: linux::KernelTimespec
    if linux::clock_gettime(linux::CLOCK_MONOTONIC, unsafe &a) != 0 { return 40 }
    var res: linux::KernelTimespec
    if linux::clock_getres(linux::CLOCK_MONOTONIC, unsafe &res) != 0 { return 41 }
    if res.tv_sec != 0 || res.tv_nsec <= 0 { return 42 }
    var nap: linux::KernelTimespec
    nap.tv_nsec = 2000000
    if linux::clock_nanosleep(linux::CLOCK_MONOTONIC, 0, unsafe &nap, &null) != 0 { return 43 }
    if linux::clock_gettime(linux::CLOCK_MONOTONIC, unsafe &b) != 0 { return 44 }
    var dt = (b.tv_sec - a.tv_sec) * 1000000000 + (b.tv_nsec - a.tv_nsec)
    if dt < 2000000 { return 45 }
    if !eq(linux::clock_gettime(9999, unsafe &a), linux::EINVAL) { return 46 }
    return 0
}

fn random() -> i32 {
    var buf: [u8; 32]
    if linux::getrandom(unsafe &buf[0], 32, 0) != 32 { return 50 }
    if linux::getrandom(unsafe &buf[0], 32, linux::GRND_NONBLOCK) != 32 { return 51 }
    if !eq(linux::getrandom(unsafe &buf[0], 32, 0xffff0000), linux::EINVAL) { return 52 }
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
