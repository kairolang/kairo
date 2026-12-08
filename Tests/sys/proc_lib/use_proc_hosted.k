// Calls the sys functions of the hosted modules process and osthread, and
// fs::copy, so each type-checks on every hosted target.

import sys::error::*
import sys::fs
import sys::handle
import sys::os_str::*
import sys::osthread
import sys::process

fn copies() panic(FsError!) -> u64 {
    var d = fs::open_at(fs::cwd(), OsStr::of("./sys_use_proc/../x.txt"), fs::OpenOptions { read: true })
    return fs::copy(OsStr::of("sys_use_proc_a.txt"), OsStr::of("sys_use_proc_b.txt"))
}

fn children() panic(SpawnError!) -> u32 {
    const a: [OsStr; 2] = [OsStr::of("-c"), OsStr::of("exit 3")]
    const e: [OsStr; 1] = [OsStr::of("A=1")]
    var c = process::start(process::Command {
        program: OsStr::of("sh"),
        args: a[0..2],
        env: e[0..1],
        cwd: OsStr::of("/"),
        stdin: process::Stdio::Null,
        stdout: process::Stdio::Given { handle: handle::stderr() },
    })
    const early: process::ExitStatus? = c.try_wait()
    c.kill()
    var n: u32 = 0
    match c.wait() {
        case .Exited(var code) { n = code as u32 }
        case .Signaled(var signal) { n = signal as u32 }
    }
    const h = c.handle()
    const p = process::exe_path()
    return n + process::id() + c.pid()
}

fn noop(arg: unsafe *void) {}

fn threads() panic(SpawnError!) -> u64 {
    var t = unsafe osthread::create(noop, &null, osthread::Options { stack_size: 65536 })
    osthread::join(t)
    var u = unsafe osthread::create(noop, &null, osthread::Options {})
    osthread::detach(u)
    osthread::yield_now()
    osthread::set_name(b"use")
    return osthread::current_id() + osthread::min_stack() as u64
}

fn ends(code: i32) -> ! {
    if code == 1 { process::exit_now(1) }
    if code == 2 { process::abort() }
    process::exit(code)
}
