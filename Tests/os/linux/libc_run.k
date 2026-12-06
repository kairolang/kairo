// The libc-backed calls of os::linux on the host: threads,
// spawn and wait, a signal handler, the loader, the auxiliary vector, the
// environment, the vDSO clock, DNS and errno. Each check returns its own
// exit code; errno is checked after a failing call.

import os::*
import os::*
import std::ctypes::c_char

var hits: i32 = 0

fn on_usr1(sig: i32) {
    hits = hits + sig
}

fn worker(arg: unsafe *void) -> unsafe *void {
    return arg
}

fn threads() unsafe -> i32 {
    var attr: linux::PthreadAttr
    if linux::pthread_attr_init(&attr as unsafe *linux::PthreadAttr) != 0 { return 10 }
    if linux::pthread_attr_setstacksize(&attr as unsafe *linux::PthreadAttr, 1 << 20) != 0 { return 11 }
    if linux::pthread_attr_setguardsize(&attr as unsafe *linux::PthreadAttr, 4096) != 0 { return 12 }
    var th: linux::PthreadT
    var token: i32 = 9
    if linux::pthread_create(&th as unsafe *linux::PthreadT, &attr as unsafe *const linux::PthreadAttr, worker, &token as unsafe *void) != 0 { return 13 }
    var back: unsafe *void = &null
    if linux::pthread_join(th, &back as unsafe *unsafe *void) != 0 { return 14 }
    if back != &token as unsafe *void { return 15 }
    linux::pthread_attr_destroy(&attr as unsafe *linux::PthreadAttr)
    if linux::pthread_setname_np(linux::pthread_self(), "kos-smoke".c_str()) != 0 { return 16 }
    if linux::pthread_setname_np(linux::pthread_self(), "a-name-longer-than-15".c_str()) != linux::ERANGE { return 17 }
    return 0
}

fn spawn_child() unsafe -> i32 {
    var fa: linux::PosixSpawnFileActions
    if linux::posix_spawn_file_actions_init(&fa as unsafe *linux::PosixSpawnFileActions) != 0 { return 20 }
    var at: linux::PosixSpawnAttr
    if linux::posix_spawnattr_init(&at as unsafe *linux::PosixSpawnAttr) != 0 { return 21 }
    if linux::posix_spawnattr_setflags(&at as unsafe *linux::PosixSpawnAttr, linux::POSIX_SPAWN_SETSIGMASK) != 0 { return 22 }
    var argv: [unsafe *c_char; 3]
    argv[0] = "sh".c_str() as unsafe *c_char
    argv[1] = "-c".c_str() as unsafe *c_char
    argv[2] = &null
    var pid: linux::PidT = 0
    var ex: [unsafe *c_char; 4]
    ex[0] = "sh".c_str() as unsafe *c_char
    ex[1] = "-c".c_str() as unsafe *c_char
    ex[2] = "exit 7".c_str() as unsafe *c_char
    ex[3] = &null
    if linux::posix_spawnp(&pid as unsafe *linux::PidT, "sh".c_str(), &fa as unsafe *const linux::PosixSpawnFileActions, &at as unsafe *const linux::PosixSpawnAttr, &ex[0] as unsafe *const unsafe *c_char, linux::environ() as unsafe *const unsafe *c_char) != 0 { return 23 }
    var status: i32 = 0
    if linux::wait4(pid, &status as unsafe *i32, 0, &null) != pid as isize { return 24 }
    if !linux::wifexited(status) || linux::wexitstatus(status) != 7 { return 25 }
    if linux::posix_spawn(&pid as unsafe *linux::PidT, "/nonexistent/kos".c_str(), &null, &null, &argv[0] as unsafe *const unsafe *c_char, &null) != linux::ENOENT {
        // both libcs report a failed exec as posix_spawn's result
        return 26
    }
    linux::posix_spawn_file_actions_destroy(&fa as unsafe *linux::PosixSpawnFileActions)
    linux::posix_spawnattr_destroy(&at as unsafe *linux::PosixSpawnAttr)
    return 0
}

fn signals() unsafe -> i32 {
    var act: linux::Sigaction
    linux::sigemptyset(&act.sa_mask as unsafe *linux::SigSet)
    linux::sigaction_set_handler(&act as unsafe *linux::Sigaction, on_usr1)
    if linux::sigaction(linux::SIGUSR1, &act as unsafe *const linux::Sigaction, &null) != 0 { return 30 }
    if linux::raise(linux::SIGUSR1) != 0 || hits != linux::SIGUSR1 { return 31 }
    linux::sigaction_set_handler(&act as unsafe *linux::Sigaction, linux::sig_dfl())
    if linux::sigaction(linux::SIGUSR1, &act as unsafe *const linux::Sigaction, &null) != 0 { return 32 }
    linux::set_err(0)
    if linux::sigaction(linux::SIGKILL, &act as unsafe *const linux::Sigaction, &null) != -1 || linux::err() != linux::EINVAL { return 33 }
    if linux::sigrtmin() < 32 || linux::sigrtmax() <= linux::sigrtmin() { return 34 }
    return 0
}

fn rest() unsafe -> i32 {
    var unsafe *h = linux::dlopen("libc.so.6".c_str(), linux::RTLD_NOW)
    if h == &null {
        // static musl has no dynamic loader: dlopen fails and says why
        if linux::dlerror() == &null { return 40 }
    } else {
        if linux::dlsym(h, "getpid".c_str()) == &null { return 41 }
        linux::dlclose(h)
    }
    if linux::getauxval(linux::AT_PAGESZ) < 4096 { return 42 }
    if linux::environ() == &null { return 43 }
    var ts: linux::Timespec
    if linux::libc_clock_gettime(linux::CLOCK_MONOTONIC, &ts as unsafe *linux::Timespec) != 0 { return 44 }
    var res: unsafe *linux::AddrInfo = &null
    if linux::getaddrinfo("127.0.0.1".c_str(), "80".c_str(), &null, &res as unsafe *unsafe *linux::AddrInfo) != 0 { return 45 }
    linux::freeaddrinfo(res)
    if linux::gai_strerror(linux::EAI_NONAME) == &null { return 46 }
    linux::set_err(0)
    if linux::isatty(-1) != 0 || linux::err() != linux::EBADF { return 47 }
    return 0
}

fn main() -> i32 {
    var r = threads()
    if r != 0 { return r }
    r = spawn_child()
    if r != 0 { return r }
    r = signals()
    if r != 0 { return r }
    return rest()
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: run-x86_64-linux-gnu, run-x86_64-linux-musl
// RUN: rm -f %t-gnu.exe %t-musl.exe
// RUN: %kairo %s --target x86_64-linux-gnu -o %t-gnu.exe
// RUN: %t-gnu.exe
// RUN: %kairo %s --target x86_64-linux-musl -o %t-musl.exe
// RUN: %t-musl.exe
