// The libc-backed calls of os::linux on the host: threads,
// spawn and wait, a signal handler, the loader, the auxiliary vector, the
// environment, the vDSO clock, DNS and errno. Each check returns its own
// exit code; errno is checked after a failing call.

eval if defined!(__linux__) {
    import os::linux::elf_misc as linux_elf_misc
    import os::linux::libc as linux_libc
    import os::linux::sys as linux_sys
}
eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    import os::posix::errno as posix_errno
    import os::posix::libc as posix_libc
    import os::posix::misc as posix_misc
    import os::posix::types as posix_types
}
import std::ctypes::c_char

var hits: i32 = 0

fn on_usr1(sig: i32) {
    hits = hits + sig
}

fn worker(arg: unsafe *void) -> unsafe *void {
    return arg
}

fn threads() unsafe -> i32 {
    var attr: posix_types::PthreadAttr
    if posix_libc::pthread_attr_init(&attr as unsafe *posix_types::PthreadAttr) != 0 {
        return 10
    }

    if posix_libc::pthread_attr_setstacksize(
        &attr as unsafe *posix_types::PthreadAttr,
        1 << 20,
    ) != 0 {
        return 11
    }

    if posix_libc::pthread_attr_setguardsize(
        &attr as unsafe *posix_types::PthreadAttr,
        4096,
    ) != 0 {
        return 12
    }

    var th:    posix_types::PthreadT
    var token: i32             = 9
    if posix_libc::pthread_create(
        &th as unsafe *posix_types::PthreadT,
        &attr as unsafe *const posix_types::PthreadAttr,
        worker,
        &token as unsafe *void,
    ) != 0 {
        return 13
    }

    var back: unsafe *void = &null
    if posix_libc::pthread_join(th, &back as unsafe *unsafe *void) != 0 {
        return 14
    }

    if back != &token as unsafe *void {
        return 15
    }

    posix_libc::pthread_attr_destroy(&attr as unsafe *posix_types::PthreadAttr)
    if linux_libc::pthread_setname_np(posix_libc::pthread_self(), "os-smoke".c_str()) != 0 {
        return 16
    }

    if linux_libc::pthread_setname_np(
        posix_libc::pthread_self(),
        "a-name-longer-than-15".c_str(),
    ) != posix_errno::ERANGE {
        return 17
    }

    return 0
}

fn spawn_child() unsafe -> i32 {
    var fa: posix_types::PosixSpawnFileActions
    if posix_libc::posix_spawn_file_actions_init(
        &fa as unsafe *posix_types::PosixSpawnFileActions,
    ) != 0 {
        return 20
    }

    var at: posix_types::PosixSpawnAttr
    if posix_libc::posix_spawnattr_init(&at as unsafe *posix_types::PosixSpawnAttr) != 0 {
        return 21
    }

    if posix_libc::posix_spawnattr_setflags(
        &at as unsafe *posix_types::PosixSpawnAttr,
        posix_misc::POSIX_SPAWN_SETSIGMASK,
    ) != 0 {
        return 22
    }

    var argv: [unsafe *c_char; 3]
    argv[0] = unsafe ("sh".c_ptr() as unsafe *const c_char as unsafe *c_char)
    argv[1] = unsafe ("-c".c_ptr() as unsafe *const c_char as unsafe *c_char)
    argv[2] = &null
    var pid: posix_types::PidT         = 0
    var ex:  [unsafe *c_char; 4]
    ex[0] = unsafe ("sh".c_ptr() as unsafe *const c_char as unsafe *c_char)
    ex[1] = unsafe ("-c".c_ptr() as unsafe *const c_char as unsafe *c_char)
    ex[2] = unsafe ("exit 7".c_ptr() as unsafe *const c_char as unsafe *c_char)
    ex[3] = &null
    if posix_libc::posix_spawnp(
        &pid as unsafe *posix_types::PidT,
        "sh".c_str(),
        &fa as unsafe *const posix_types::PosixSpawnFileActions,
        &at as unsafe *const posix_types::PosixSpawnAttr,
        &ex[0] as unsafe *const unsafe *c_char,
        linux_libc::environ() as unsafe *const unsafe *c_char,
    ) != 0 {
        return 23
    }

    var status: i32 = 0
    if linux_sys::wait4(pid, &status as unsafe *i32, 0, &null) != pid as isize {
        return 24
    }

    if !posix_types::wifexited(status) || posix_types::wexitstatus(status) != 7 {
        return 25
    }

    if posix_libc::posix_spawn(
        &pid as unsafe *posix_types::PidT,
        "/nonexistent/os".c_str(),
        &null,
        &null,
        &argv[0] as unsafe *const unsafe *c_char,
        &null,
    ) != posix_errno::ENOENT {
        // both libcs report a failed exec as posix_spawn's result
        return 26
    }

    posix_libc::posix_spawn_file_actions_destroy(
        &fa as unsafe *posix_types::PosixSpawnFileActions,
    )

    posix_libc::posix_spawnattr_destroy(&at as unsafe *posix_types::PosixSpawnAttr)
    return 0
}

fn signals() unsafe -> i32 {
    var act: posix_types::Sigaction
    posix_libc::sigemptyset(&act.sa_mask as unsafe *posix_types::SigSet)
    linux_libc::sigaction_set_handler(&act as unsafe *posix_types::Sigaction, on_usr1)
    if posix_libc::sigaction(
        posix_misc::SIGUSR1,
        &act as unsafe *const posix_types::Sigaction,
        &null,
    ) != 0 {
        return 30
    }

    if posix_libc::raise(posix_misc::SIGUSR1) != 0 || hits != posix_misc::SIGUSR1 {
        return 31
    }

    linux_libc::sigaction_set_handler(
        &act as unsafe *posix_types::Sigaction,
        posix_libc::sig_dfl(),
    )

    if posix_libc::sigaction(
        posix_misc::SIGUSR1,
        &act as unsafe *const posix_types::Sigaction,
        &null,
    ) != 0 {
        return 32
    }

    posix_libc::set_err(0)
    if posix_libc::sigaction(
        posix_misc::SIGKILL,
        &act as unsafe *const posix_types::Sigaction,
        &null,
    ) != -1
        || posix_libc::err() != posix_errno::EINVAL {
        return 33
    }

    if linux_libc::sigrtmin() < 32 || linux_libc::sigrtmax() <= linux_libc::sigrtmin() {
        return 34
    }

    return 0
}

fn rest() unsafe -> i32 {
    var unsafe *h = posix_libc::dlopen("libc.so.6".c_str(), posix_misc::RTLD_NOW)
    if h == &null {
        // static musl has no dynamic loader: dlopen fails and says why
        if posix_libc::dlerror() == &null {
            return 40
        }
    } else {
        if posix_libc::dlsym(h, "getpid".c_str()) == &null {
            return 41
        }

        posix_libc::dlclose(h)
    }

    if linux_libc::getauxval(linux_elf_misc::AT_PAGESZ) < 4096 {
        return 42
    }

    if linux_libc::environ() == &null {
        return 43
    }

    var ts: posix_types::Timespec
    if linux_libc::libc_clock_gettime(
        posix_misc::CLOCK_MONOTONIC,
        &ts as unsafe *posix_types::Timespec,
    ) != 0 {
        return 44
    }

    var res: unsafe *posix_types::AddrInfo = &null
    if posix_libc::getaddrinfo(
        "127.0.0.1".c_str(),
        "80".c_str(),
        &null,
        &res as unsafe *unsafe *posix_types::AddrInfo,
    ) != 0 {
        return 45
    }

    posix_libc::freeaddrinfo(res)
    if posix_libc::gai_strerror(posix_misc::EAI_NONAME) == &null {
        return 46
    }

    posix_libc::set_err(0)
    if posix_libc::isatty(-1) != 0 || posix_libc::err() != posix_errno::EBADF {
        return 47
    }

    return 0
}

fn main() -> i32 {
    var r = unsafe threads()
    if r != 0 {
        return r
    }

    r = unsafe spawn_child()
    if r != 0 {
        return r
    }

    r = unsafe signals()
    if r != 0 {
        return r
    }

    return unsafe rest()
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: run-x86_64-linux-gnu, run-x86_64-linux-musl
// RUN: rm -f %t-gnu.exe %t-musl.exe
// RUN: %kairo %s --target x86_64-linux-gnu -o %t-gnu.exe
// RUN: %t-gnu.exe
// RUN: %kairo %s --target x86_64-linux-musl -o %t-musl.exe
// RUN: %t-musl.exe
