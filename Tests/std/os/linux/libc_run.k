// The libc-backed calls of std::os::linux::libc on the host: threads,
// spawn and wait, a signal handler, the loader, the auxiliary vector, the
// environment, the vDSO clock, DNS and errno. Each check returns its own
// exit code; errno is checked after a failing call.

import std::os::linux::libc as l
import std::os::linux::sys as k
import std::ctypes::c_char

var hits: i32 = 0

fn on_usr1(sig: i32) {
    hits = hits + sig
}

fn worker(arg: unsafe *void) -> unsafe *void {
    return arg
}

fn threads() unsafe -> i32 {
    var attr: l::PthreadAttr
    if l::pthread_attr_init(&attr as unsafe *l::PthreadAttr) != 0 { return 10 }
    if l::pthread_attr_setstacksize(&attr as unsafe *l::PthreadAttr, 1 << 20) != 0 { return 11 }
    if l::pthread_attr_setguardsize(&attr as unsafe *l::PthreadAttr, 4096) != 0 { return 12 }
    var th: l::PthreadT
    var token: i32 = 9
    if l::pthread_create(&th as unsafe *l::PthreadT, &attr as unsafe *const l::PthreadAttr, worker, &token as unsafe *void) != 0 { return 13 }
    var back: unsafe *void = &null
    if l::pthread_join(th, &back as unsafe *unsafe *void) != 0 { return 14 }
    if back != &token as unsafe *void { return 15 }
    l::pthread_attr_destroy(&attr as unsafe *l::PthreadAttr)
    if l::pthread_setname_np(l::pthread_self(), "kos-smoke".c_str()) != 0 { return 16 }
    if l::pthread_setname_np(l::pthread_self(), "a-name-longer-than-15".c_str()) != l::ERANGE { return 17 }
    return 0
}

fn spawn_child() unsafe -> i32 {
    var fa: l::PosixSpawnFileActions
    if l::posix_spawn_file_actions_init(&fa as unsafe *l::PosixSpawnFileActions) != 0 { return 20 }
    var at: l::PosixSpawnAttr
    if l::posix_spawnattr_init(&at as unsafe *l::PosixSpawnAttr) != 0 { return 21 }
    if l::posix_spawnattr_setflags(&at as unsafe *l::PosixSpawnAttr, l::POSIX_SPAWN_SETSIGMASK) != 0 { return 22 }
    var argv: [unsafe *c_char; 3]
    argv[0] = "sh".c_str() as unsafe *c_char
    argv[1] = "-c".c_str() as unsafe *c_char
    argv[2] = &null
    var pid: l::PidT = 0
    var ex: [unsafe *c_char; 4]
    ex[0] = "sh".c_str() as unsafe *c_char
    ex[1] = "-c".c_str() as unsafe *c_char
    ex[2] = "exit 7".c_str() as unsafe *c_char
    ex[3] = &null
    if l::posix_spawnp(&pid as unsafe *l::PidT, "sh".c_str(), &fa as unsafe *const l::PosixSpawnFileActions, &at as unsafe *const l::PosixSpawnAttr, &ex[0] as unsafe *const unsafe *c_char, l::environ() as unsafe *const unsafe *c_char) != 0 { return 23 }
    var status: i32 = 0
    if k::wait4(pid, &status as unsafe *i32, 0, &null) != pid as isize { return 24 }
    if !l::wifexited(status) || l::wexitstatus(status) != 7 { return 25 }
    if l::posix_spawn(&pid as unsafe *l::PidT, "/nonexistent/kos".c_str(), &null, &null, &argv[0] as unsafe *const unsafe *c_char, &null) != l::ENOENT {
        // both libcs report a failed exec as posix_spawn's result
        return 26
    }
    l::posix_spawn_file_actions_destroy(&fa as unsafe *l::PosixSpawnFileActions)
    l::posix_spawnattr_destroy(&at as unsafe *l::PosixSpawnAttr)
    return 0
}

fn signals() unsafe -> i32 {
    var act: l::Sigaction
    l::sigemptyset(&act.sa_mask as unsafe *l::SigSet)
    l::sigaction_set_handler(&act as unsafe *l::Sigaction, on_usr1)
    if l::sigaction(l::SIGUSR1, &act as unsafe *const l::Sigaction, &null) != 0 { return 30 }
    if l::raise(l::SIGUSR1) != 0 || hits != l::SIGUSR1 { return 31 }
    l::sigaction_set_handler(&act as unsafe *l::Sigaction, l::sig_dfl())
    if l::sigaction(l::SIGUSR1, &act as unsafe *const l::Sigaction, &null) != 0 { return 32 }
    l::set_err(0)
    if l::sigaction(l::SIGKILL, &act as unsafe *const l::Sigaction, &null) != -1 || l::err() != l::EINVAL { return 33 }
    if l::sigrtmin() < 32 || l::sigrtmax() <= l::sigrtmin() { return 34 }
    return 0
}

fn rest() unsafe -> i32 {
    var unsafe *h = l::dlopen("libc.so.6".c_str(), l::RTLD_NOW)
    if h == &null {
        // static musl has no dynamic loader: dlopen fails and says why
        if l::dlerror() == &null { return 40 }
    } else {
        if l::dlsym(h, "getpid".c_str()) == &null { return 41 }
        l::dlclose(h)
    }
    if l::getauxval(l::AT_PAGESZ) < 4096 { return 42 }
    if l::environ() == &null { return 43 }
    var ts: l::Timespec
    if l::clock_gettime(l::CLOCK_MONOTONIC, &ts as unsafe *l::Timespec) != 0 { return 44 }
    var res: unsafe *l::AddrInfo = &null
    if l::getaddrinfo("127.0.0.1".c_str(), "80".c_str(), &null, &res as unsafe *unsafe *l::AddrInfo) != 0 { return 45 }
    l::freeaddrinfo(res)
    if l::gai_strerror(l::EAI_NONAME) == &null { return 46 }
    l::set_err(0)
    if l::isatty(-1) != 0 || l::err() != l::EBADF { return 47 }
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
