// sys::process starts this program again as a child and reads how it
// ended: an exit code comes back from wait; try_wait is null while the
// child runs and the status after, and a second try_wait or wait after the
// reap returns the same status without waiting on the pid again; kill ends
// a sleeping child by a signal; a Null and a Given standard handle reach
// the child; a missing program is NotFound; the environment and directory
// a Command names are the child's.

import sys::args
import sys::env
import sys::error::*
import sys::fs
import sys::handle
import sys::os_str::*
import sys::process
import sys::time

// what the child does, by its first argument
fn child(mode: OsStr) -> i32 {
    const m = mode.bytes()
    if m[0] == 0x65 { // "exit": the code the parent checks
        process::exit(42)
    }

    if m[0] == 0x73 { // "sleep": until killed
        time::sleep_ns(60000000000)
        return 1
    }

    if m[0] == 0x77 { // "write": to stdout, which the parent made a file
        try {
            handle::write(handle::stdout(), b"from the child")
            // stdin is the null device: at its end at once
            var buf: [u8; 4]
            var view: [u8;] = buf[0..4]
            if handle::read(handle::stdin(), &view) != 0 { return 3 }
        } catch {
            return 2
        }
        return 0
    }

    if m[0] == 0x76 { // "vars": the env and directory the parent gave
        const v: OsString? = env::get(OsStr::of("SYS_PROC_VAR"))
        if v == null || v.size() != 3 { return 4 }
        if env::get(OsStr::of("SYS_TEST_DIR")) != null { return 5 }
        try {
            if !fs::exists(OsStr::of("marker")) { return 6 }
        } catch {
            return 7
        }
        return 0
    }

    return 9
}

fn run(self_path: OsStr) panic(SpawnError!) -> i32 {
    const exit_args: [OsStr; 1] = [OsStr::of("exit")]
    var c = process::start(process::Command { program: self_path, args: exit_args[0..1], env: null, cwd: null })
    if c.pid() == 0 || c.pid() == process::id() { return 10 }
    match c.wait() {
        case .Exited(var code) { if code != 42 { return 11 } }
        default { return 12 }
    }

    // after the reap: the same status, and no wait on a pid that may be reused
    const again: process::ExitStatus? = c.try_wait()
    if again == null { return 13 }
    match c.wait() {
        case .Exited(var code) { if code != 42 { return 14 } }
        default { return 15 }
    }
    c.kill()

    const sleep_args: [OsStr; 1] = [OsStr::of("sleep")]
    var s = process::start(process::Command { program: self_path, args: sleep_args[0..1], env: null, cwd: null })
    if s.try_wait() != null { return 20 }
    s.kill()
    // Windows has no signals: TerminateProcess ends the child with code 1
    eval if defined!(_WIN32) {
        match s.wait() {
            case .Exited(var code) { if code != 1 { return 21 } }
            default { return 22 }
        }
    } else {
        match s.wait() {
            case .Signaled(var signal) { if signal != 9 { return 21 } }
            default { return 22 }
        }
    }
    if s.try_wait() == null { return 23 }
    // killing a child that has ended is no error
    s.kill()

    // try_wait sees the end without blocking
    var e = process::start(process::Command { program: self_path, args: exit_args[0..1], env: null, cwd: null })
    var seen: process::ExitStatus? = null
    var spins: i32 = 0
    while seen == null && spins < 2000 {
        seen = e.try_wait()
        time::sleep_ns(5000000)
        ++spins
    }
    if seen == null { return 24 }

    // stdout a file, stdin the null device
    try {
        var out = fs::open(OsStr::of("out.txt"), fs::OpenOptions { write: true, create_new: true })
        const write_args: [OsStr; 1] = [OsStr::of("write")]
        var w = process::start(process::Command {
            program: self_path,
            args: write_args[0..1],
            env: null,
            cwd: null,
            stdin: process::Stdio::Null,
            stdout: process::Stdio::Given { handle: out.raw() },
        })
        match w.wait() {
            case .Exited(var code) { if code != 0 { return 30 + code } }
            default { return 39 }
        }
        if fs::size(OsStr::of("out.txt")) != 14 { return 40 }

        fs::create_dir(OsStr::of("sub"), 0o755)
        var mark = fs::open(OsStr::of("sub/marker"), fs::OpenOptions { write: true, create_new: true })
    } catch {
        return 41
    }

    // an environment of its own, and a directory
    const vars_args: [OsStr; 1] = [OsStr::of("vars")]
    const vars_env: [OsStr; 1] = [OsStr::of("SYS_PROC_VAR=abc")]
    var v = process::start(process::Command {
        program: self_path,
        args: vars_args[0..1],
        env: vars_env[0..1],
        cwd: OsStr::of("sub"),
    })
    match v.wait() {
        case .Exited(var code) { if code != 0 { return 50 + code } }
        default { return 59 }
    }

    try {
        process::start(process::Command { program: OsStr::of("sys-proc-no-such-program"), args: exit_args[0..0], env: null, cwd: null })
        return 60
    } catch e: NotFound {
    }

    return 0
}

fn main() -> i32 {
    const mode: OsStr? = args::get(1)
    if mode != null {
        return child(mode)
    }

    const dir: OsString? = env::get(OsStr::of("SYS_TEST_DIR"))
    if dir == null { return 100 }
    try {
        fs::set_current_dir(dir.as_os_str())
        const me = process::exe_path()
        return run(me.as_os_str())
    } catch {
        return 101
    }
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, host-linux
// RUN: rm -rf %t.sys %t.dir %t.exe && mkdir %t.dir
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --sys-dir %t.sys %s -o %t.exe
// RUN: env SYS_TEST_DIR=%t.dir %t.exe
