/// --- The Kairo Project -------------------------- Lib/sys/process.k --- ///
///
///   sys::process: this process (its id, its file, its end) and the
///   programs it starts. A started program is a `Child`, which owns what
///   the OS identifies it by: a pidfd on Linux 5.3 and later, the process
///   handle on Windows, the pid elsewhere. The first wait that sees the
///   child end keeps its status, so a later wait, try_wait or kill never
///   reaches a pid the OS has handed to another process.
///
///   How each target starts a program:
///   - Linux: libc's clone with CLONE_VM | CLONE_VFORK | CLONE_PIDFD. The
///     child runs on a stack of its own in this process's memory until
///     its execve, so nothing is copied; the caller sleeps meanwhile. It
///     resets every caught signal, sets up its standard handles and
///     directory, unblocks signals and execs. A kernel before 5.2 ignores
///     CLONE_PIDFD, and 5.2's pidfd cannot be polled: below 5.3 the child
///     is known by its pid.
///   - macOS, FreeBSD, NetBSD: posix_spawnp with file actions.
///   - Windows: CreateProcessW, with exactly the three standard handles
///     inherited (PROC_THREAD_ATTRIBUTE_HANDLE_LIST).
///   A child starts with no signal blocked and SIGPIPE at its default; a
///   signal this process ignores stays ignored.
///
///   Written by hand: starting a program is a sequence of calls, not one.
///   The algorithms follow musl's posix_spawn (the clone child), glibc's
///   spawni (the signal reset) and Rust std's process code (Windows
///   argument quoting, the handle list).
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import builtin::ctypes::c_char
import builtin::ctypes::c_wchar
import module::cold
import module::env
import module::env::EnvLock
import module::error::*
import module::handle::Handle
import module::handle::RawHandle
import module::os_str::*
import module::start as sys_start

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    import os::posix::errno as posix_errno
    import os::posix::fcntl as posix_fcntl
    import os::posix::libc as posix_libc
    import os::posix::misc as posix_misc
    import os::posix::siginfo_consts as posix_siginfo
    import os::posix::types as posix_types
}

eval if defined!(__linux__) {
    import os::linux::libc as linux_libc
    import os::linux::shim as linux_shim
    import os::linux::sys as linux_sys
    import os::linux::types as linux_types
    import module::signal
}

eval if defined!(__APPLE__) {
    import module::fs
    import os::darwin::libc as darwin_libc
}

eval if defined!(__FreeBSD__) {
    import os::freebsd::libc as freebsd_libc
    import os::freebsd::sysctl as freebsd_sysctl
}

eval if defined!(__NetBSD__) {
    import os::netbsd::libc as netbsd_libc
    import os::netbsd::sysctl as netbsd_sysctl
}

eval if defined!(_WIN32) {
    import os::windows::minwinbase as win_minwinbase
    import os::windows::misc as win_misc
    import os::windows::sys as win
    import os::windows::types as win_types
    import os::windows::winbase as win_base
    import os::windows::winerror_error as winerror
    import os::windows::winnt_misc as winnt
}

// --- this process -----------------------------------------------------------

/// The id of this process.
//@ posix:   getpid() => r as u32
//@ windows: GetCurrentProcessId()
pub fn id() -> u32

/// Ends the process with `code`: runs the exit handlers and flushes the C
/// streams first. Windows reports the code as an unsigned 32-bit number.
pub fn exit(code: i32) -> ! {
    eval if defined!(_WIN32) {
        win::ExitProcess(code as u32)
    } else {
        posix_libc::exit(code)
    }
}

/// Ends the process with `code` at once: no exit handlers, no flushing.
pub fn exit_now(code: i32) -> ! {
    eval if defined!(_WIN32) {
        win::TerminateProcess(win::GetCurrentProcess(), code as u32)
        // TerminateProcess on this process does not return
        win::ExitProcess(code as u32)
    } else {
        posix_libc::exit_now(code)
    }
}

/// Ends the process abnormally: SIGABRT, or exit code 3 on Windows.
pub fn abort() -> ! {
    eval if defined!(_WIN32) {
        win::TerminateProcess(win::GetCurrentProcess(), 3)
        win::ExitProcess(3)
    } else {
        posix_libc::abort()
    }
}

/// The path of the file this process runs. Linux reads /proc/self/exe,
/// which names the file even after a rename; macOS gives the path it was
/// started by, resolved with realpath so no link or ".." is left; FreeBSD
/// and NetBSD ask the kernel; Windows gives the module's path.
//@ linux:   readlinkat(AT_FDCWD, proc_self_exe(), out buf[], cap)
//@ darwin:  hand
//@ freebsd: hand
//@ netbsd:  hand
//@ windows: GetModuleFileNameW(this_module(), out buf[], cap)
pub fn exe_path() panic(SpawnError!) -> OsString

// --- children ---------------------------------------------------------------

/// Where a child's standard handle comes from.
pub enum Stdio {
    /// This process's own handle.
    Inherit,
    /// The null device: reads see the end, writes vanish.
    Null,
    /// `handle`, which the child receives and this process keeps.
    Given { handle: RawHandle },
}

/// What to start. `program` holding no separator is searched for in PATH
/// (POSIX: the directories of this process's PATH; Windows: PATH, after
/// the name with ".exe" added when it has no extension). The child's
/// first argument is `program`.
pub struct Command {
    /// The program to run: a path, or a name searched for in PATH.
    pub var program: OsStr
    /// The arguments after the first.
    pub var args: [const OsStr;]
    /// Null: this process's environment. Else exactly these "NAME=value"
    /// entries.
    pub var env: [const OsStr;]?
    /// Null: this process's directory. A relative `program` with a
    /// separator is found from the child's directory on POSIX and from
    /// this process's on Windows.
    pub var cwd: OsStr?
    /// Where the child reads its input from.
    pub var stdin: Stdio = Stdio::Inherit
    /// Where the child writes its output to.
    pub var stdout: Stdio = Stdio::Inherit
    /// Where the child writes its errors to.
    pub var stderr: Stdio = Stdio::Inherit
}

/// How a child ended.
pub enum ExitStatus {
    /// It exited with `code` (Windows: the 32 bits as an i32).
    Exited { code: i32 },
    /// A signal ended it (never on Windows).
    Signaled { signal: i32 },
}

/// A started program. Moves, never copies. Dropping it closes the pidfd or
/// process handle and neither waits nor kills: a child never waited for
/// stays a zombie on POSIX until this process ends. 24 bytes: the status
/// is kept once seen, so no call after it names a reused pid.
pub class Child {
    priv var _pid:    u32
    priv var _handle: RawHandle
    priv var _status: ExitStatus?

    priv fn Child(self, pid: u32, handle: RawHandle) {
        self._pid    = pid
        self._handle = handle
    }

    /// Takes the child from `other`, which is left empty.
    @move
    pub fn Child(self, other: Self) {
        self._pid     = other._pid
        self._handle  = other._handle
        self._status  = other._status
        other._handle = RawHandle { value: -1 }
    }

    /// Closes the process handle without waiting for the child or killing it.
    pub fn op finally(self) {
        if self._handle.value != -1 {
            close_owned(self._handle)
        }
    }

    /// The child's process id.
    pub fn pid(const self) -> u32 {
        return self._pid
    }

    /// The pidfd (Linux) or process handle (Windows) that becomes ready
    /// when the child ends, for sys::poll; -1 where there is none (POSIX
    /// without a pidfd: watch SIGCHLD).
    pub fn handle(const self) -> RawHandle {
        return self._handle
    }

    /// What `sys::poll::Poller::watch_exit` takes for this child: `handle`,
    /// or the process id where there is none (macOS, the BSDs, Linux before
    /// 5.3).
    pub fn exit_watch(const self) -> RawHandle {
        if self._handle.value != -1 {
            return self._handle
        }

        return RawHandle { value: self._pid as isize }
    }

    /// Waits for the child to end and returns how it ended. On POSIX the
    /// first such call reaps it; every later call returns the same status.
    pub fn wait(self) panic(SpawnError!) -> ExitStatus {
        loop {
            const s: ExitStatus? = self._status
            if s != null {
                return s
            }

            self._status = reap(self._pid, self._handle, true)
        }
    }

    /// How the child ended, or null while it runs. Never blocks.
    pub fn try_wait(self) panic(SpawnError!) -> ExitStatus? {
        if self._status == null {
            self._status = reap(self._pid, self._handle, false)
        }

        return self._status
    }

    /// Ends the child at once: SIGKILL, or TerminateProcess with code 1.
    /// A child that has ended already is left alone.
    pub fn kill(self) panic(SpawnError!) {
        if self._status == null {
            kill_child(self._pid, self._handle)
        }
    }
}

/// Starts `cmd`. NotFound: no program by that name. PermissionDenied: the
/// file is not executable. IoError ArgumentListTooLong (E2BIG): the
/// arguments and environment exceed the OS limit. A zero byte in any
/// string, or a ".bat" or ".cmd" program on Windows (cmd.exe splits its
/// line by other rules), is InvalidInput.
//@ linux:   hand
//@ posix:   hand
//@ windows: hand
pub fn start(cmd: Command) panic(SpawnError!) -> Child

// --- by hand ----------------------------------------------------------------

// Terminated strings and the null-terminated array of pointers to them that
// execve and posix_spawn take. The array is valid while this object is and
// nothing is added after `array`.
priv class CStrs {
    priv var _bytes: [u8]
    priv var _ends:  [usize]
    priv var _ptrs:  [usize]
    // a zero byte inside a string: the OS would read a shorter one
    priv var _bad: bool = false

    pub fn CStrs(self) { }

    @copy fn CStrs(self, const other: Self) = delete

    // adds `a` and `b` as one string
    pub fn add(self, a: [const u8;], b: [const u8;]) {
        if nul_at(a) != a.size() || nul_at(b) != b.size() {
            self._bad = true
        }

        for c in a {
            self._bytes.push(c)
        }

        for c in b {
            self._bytes.push(c)
        }

        self._bytes.push(0)
        self._ends.push(self._bytes.size())
    }

    pub fn invalid(const self) -> bool {
        return self._bad
    }

    pub fn array(self) unsafe -> unsafe *const unsafe *const c_char {
        self._ptrs.clear()
        var start: usize = 0
        for end in self._ends {
            self._ptrs.push(unsafe (&self._bytes[start] as unsafe *u8 as usize))
            start = end
        }

        self._ptrs.push(0)
        return unsafe (&self._ptrs[0] as unsafe *usize as unsafe *const unsafe *const c_char)
    }
}

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    priv fn close_owned(h: RawHandle) {
        posix_libc::close(h.value as i32)
    }

    // Everything a POSIX start needs made before the child exists: the
    // argument and environment arrays and the descriptor each standard
    // handle is copied from (-1: inherited). Descriptors this object opened
    // are closed when it ends.
    priv class Prepared {
        pub var  argv:    CStrs
        pub var  env:     CStrs
        pub var  own_env: bool     = false
        pub var  fds:     [i32; 3]
        priv var _opened: [i32; 3]

        pub fn Prepared(self) {
            for var i: usize = 0; i < 3; ++i {
                self.fds[i]     = -1
                self._opened[i] = -1
            }
        }

        @copy fn Prepared(self, const other: Self) = delete

        pub fn op finally(self) {
            for var i: usize = 0; i < 3; ++i {
                if self._opened[i] != -1 {
                    posix_libc::close(self._opened[i])
                }
            }
        }

        pub fn fill(self, cmd: Command) panic(SpawnError!) {
            self.argv.add(cmd.program.bytes(), "".bytes())
            for a in cmd.args {
                self.argv.add(a.bytes(), "".bytes())
            }

            const envs: [const OsStr;]? = cmd.env
            if envs != null {
                self.own_env = true
                const list: [const OsStr;] = envs
                for e in list {
                    self.env.add(e.bytes(), "".bytes())
                }
            }

            if self.argv.invalid() || self.env.invalid() {
                cold::fail_spawn(cold::invalid_input())
            }

            self.source(0, cmd.stdin)
            self.source(1, cmd.stdout)
            self.source(2, cmd.stderr)
        }

        // The descriptor standard handle `n` is copied from. One that is
        // itself a standard handle other than `n` is first copied above 2:
        // an earlier dup2 in the child could replace it.
        priv fn source(self, n: usize, s: Stdio) panic(SpawnError!) {
            match s {
                case .Given(var handle) {
                    const fd = handle.value as i32
                    if fd == n as i32 {
                        return
                    }

                    if fd > 2 {
                        self.fds[n] = fd
                        return
                    }

                    const moved = posix_libc::fcntl(
                        fd,
                        posix_fcntl::F_DUPFD_CLOEXEC,
                        3,
                    )

                    if moved == -1 {
                        cold::spawn_errno_trap()
                    }

                    self._opened[n] = moved
                    self.fds[n]     = moved
                } case .Null {
                    const fd = sys_start::null_fd(posix_fcntl::O_CLOEXEC)
                    if fd == -1 {
                        cold::spawn_errno()
                    }

                    self._opened[n] = fd
                    self.fds[n]     = fd
                }
                default { }
            }
        }
    }
}

eval if defined!(__linux__) {
    // What the clone child reads and writes: made by the parent, which
    // sleeps until the child has exec'd or exited, so the child reads it
    // in place. `err` is the child's report: 0, or the errno that stopped it.
    priv struct ChildArgs {
        pub var cands: unsafe *const unsafe *const c_char = &null
        pub var argv:  unsafe *const unsafe *const c_char = &null
        pub var envp:  unsafe *const unsafe *const c_char = &null
        pub var cwd:   unsafe *const c_char               = &null
        pub var fds:   [i32; 3]
        pub var err:   i32                                = 0
    }

    // the child's own stack: its frames and libc's sigaction
    priv eval CHILD_STACK: usize = 32768

    // Runs in the child, in the parent's memory, with every signal blocked.
    // It touches only `arg`: raw syscalls, no errno, no allocation, no lock.
    priv fn clone_child(arg: unsafe *void) -> i32 {
        unsafe {
            const unsafe *a = arg as unsafe *ChildArgs
            // A handler left in place could run here, on the parent's
            // memory, once signals are unblocked: every caught signal goes
            // back to its default. Ignored ones stay ignored, but SIGPIPE.
            const last = linux_libc::sigrtmax()
            for var sig: i32 = 1; sig <= last; ++sig {
                var old: posix_types::Sigaction
                if posix_libc::sigaction(sig, &null, unsafe &old) != 0 {
                    continue
                }

                const h = posix_libc::sigaction_handler(unsafe &old)
                if h == posix_libc::sig_dfl()
                    || (h == posix_libc::sig_ign() && sig != posix_misc::SIGPIPE) {
                    continue
                }

                sys_start::sig_install(sig, posix_libc::sig_dfl(), 0, &null)
            }

            for var n: i32 = 0; n < 3; ++n {
                const fd = a->fds[n]
                if fd != -1 {
                    // dup3 with no flags leaves the copy open across execve
                    const r = linux_sys::dup3(fd, n, 0)
                    if (r as usize) >= cold::ERR_MIN {
                        a->err = (-r) as i32
                        linux_sys::exit_group(127)
                    }
                }
            }

            if a->cwd != &null {
                const r = linux_sys::chdir(a->cwd)
                if (r as usize) >= cold::ERR_MIN {
                    a->err = (-r) as i32
                    linux_sys::exit_group(127)
                }
            }

            var none: linux_types::KernelSigset
            linux_sys::rt_sigprocmask(
                posix_misc::SIG_SETMASK,
                unsafe &none,
                &null,
            )

            // execvp's rule: go on past a directory that lacks the file or
            // refuses entry; report EACCES if any refused, else the last code
            var code:  i32   = posix_errno::ENOENT
            var denied       = false
            var i:     usize = 0
            while *(a->cands + i) != &null {
                const r = linux_sys::execve(*(a->cands + i), a->argv, a->envp)
                code = (-r) as i32
                match code {
                    case posix_errno::EACCES {
                        denied = true
                    }
                    case posix_errno::ENOENT, posix_errno::ENOTDIR { }
                    default {
                        break
                    }
                }

                ++i
            }

            if denied && (code == posix_errno::ENOENT || code == posix_errno::ENOTDIR) {
                code = posix_errno::EACCES
            }

            a->err = code
            linux_sys::exit_group(127)
            return 127
        }
    }

    priv fn start_linux(cmd: Command) panic(SpawnError!) -> Child {
        var prep = Prepared()
        prep.fill(cmd)

        // the files execve tries, in order
        var   cands = CStrs()
        const prog  = cmd.program.bytes()
        if 0x2F in prog {
            cands.add(prog, "".bytes())
        } else {
            const path: OsString?   = env::get(OsStr::of("PATH"))
            var   dirs: [const u8;] = "/usr/local/bin:/bin:/usr/bin".bytes()
            if path != null {
                dirs = path.bytes()
            }

            var part: usize = 0
            for var i: usize = 0; i <= dirs.size(); ++i {
                if i == dirs.size() || dirs[i] == 0x3A {
                    // an empty entry is the current directory
                    if i == part {
                        cands.add(prog, "".bytes())
                    } else {
                        var dir: [u8]
                        for c in dirs[part..i] {
                            dir.push(c)
                        }

                        dir.push(0x2F)
                        cands.add(dir, prog)
                    }

                    part = i + 1
                }
            }
        }

        const wd: OsStr? = cmd.cwd
        var   dir        = OsStr::of("")
        if wd != null {
            dir = wd
        }

        var cwd = CPath(dir)

        if cands.invalid() || cwd.invalid() {
            cold::fail_spawn(cold::invalid_input())
        }

        var stack = [u8]::with_size(CHILD_STACK)
        var args  = ChildArgs()
        for var n: usize = 0; n < 3; ++n {
            args.fds[n] = prep.fds[n]
        }

        unsafe {
            args.cands = cands.array()
            args.argv  = prep.argv.array()
            if cmd.cwd != null {
                args.cwd = cwd.c_ptr()
            }
        }

        // the child reads the environment until its execve
        var held = EnvLock()
        unsafe {
            if prep.own_env {
                args.envp = prep.env.array()
            } else {
                args.envp = linux_libc::environ() as unsafe *const unsafe *const c_char
            }
        }

        var all:  posix_types::SigSet
        var prev: posix_types::SigSet
        unsafe posix_libc::sigfillset(unsafe &all)
        unsafe posix_libc::sigprocmask(
            posix_misc::SIG_SETMASK,
            unsafe &all,
            unsafe &prev,
        )

        // the top of the stack, 16-byte aligned as every ABI here wants
        const top = (unsafe (&stack[0] as unsafe *u8 as usize) + CHILD_STACK) & ~(15 as usize)
        var pidfd: i32 = -1
        const pid = unsafe linux_libc::clone_vfork(
            clone_child,
            unsafe (top as unsafe *void),
            unsafe (&args as unsafe *ChildArgs as unsafe *void),
            unsafe &pidfd,
        )

        const code = cold::libc_code()
        unsafe posix_libc::sigprocmask(
            posix_misc::SIG_SETMASK,
            unsafe &prev,
            &null,
        )

        if pid == -1 {
            cold::fail_spawn(code)
        }

        // a pidfd poll cannot wait on is no use: the pid does everything
        if pidfd != -1 && !signal::pidfd_pollable() {
            unsafe linux_sys::close(pidfd)
            pidfd = -1
        }

        const handle = RawHandle { value: pidfd as isize }
        if args.err != 0 {
            // the child exited with 127 before exec: reap it, then report
            reap(pid as u32, handle, true)
            close_owned_if(handle)
            cold::fail_spawn(args.err)
        }

        return Child(pid as u32, handle)
    }

    priv fn close_owned_if(h: RawHandle) {
        if h.value != -1 {
            close_owned(h)
        }
    }

    // How the child ended, from waitid's report; null when it has not.
    priv fn status_of(info: unsafe *const linux_types::SigInfo) -> ExitStatus? {
        if unsafe linux_types::siginfo_pid(info) == 0 {
            return null
        }

        const code   = unsafe linux_types::siginfo_code(info)
        const status = unsafe linux_types::siginfo_status(info)
        if code == posix_siginfo::CLD_EXITED {
            return ExitStatus::Exited { code: status }
        }

        return ExitStatus::Signaled { signal: status }
    }

    // waitid on the pid, which stays this child's until it is reaped here
    // (P_PIDFD would need 5.4); `block`: wait for the end
    priv fn reap(pid: u32, handle: RawHandle, block: bool) panic(SpawnError!) -> ExitStatus? {
        var options = posix_misc::WEXITED
        if !block {
            options = options | posix_misc::WNOHANG
        }

        loop {
            var info: linux_types::SigInfo
            const r = unsafe linux_sys::waitid(
                linux_shim::P_PID,
                pid as i32,
                unsafe &info,
                options,
                &null,
            )

            if (r as usize) < cold::ERR_MIN {
                return status_of(unsafe &info)
            }

            if (-r) as i32 == posix_errno::ECHILD {
                crash!("sys::process: the child was reaped outside its Child")
            }

            cold::spawn_neg_trap_intr(r)
        }
    }

    // ESRCH: the child has ended and nothing reaped it yet
    priv fn kill_child(pid: u32, handle: RawHandle) panic(SpawnError!) {
        var r: isize = 0
        if handle.value != -1 {
            r = unsafe linux_sys::pidfd_send_signal(
                handle.value as i32,
                posix_misc::SIGKILL,
                &null,
                0,
            )
        } else {
            r = unsafe linux_sys::kill(pid as i32, posix_misc::SIGKILL)
        }

        if (r as usize) >= cold::ERR_MIN && (-r) as i32 != posix_errno::ESRCH {
            cold::spawn_neg_trap(r)
        }
    }

    priv inline fn proc_self_exe() -> unsafe *const c_char {
        return unsafe ("/proc/self/exe".c_ptr() as unsafe *const c_char)
    }
}

// The tiers TIERS marks lost: the module's guard has failed the build, and
// these only keep Child's bodies from adding errors of their own.
eval if !(defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) || defined!(_WIN32)) {
    priv fn close_owned(h: RawHandle) { }

    priv fn reap(pid: u32, handle: RawHandle, block: bool) panic(SpawnError!) -> ExitStatus? {
        return null
    }

    priv fn kill_child(pid: u32, handle: RawHandle) panic(SpawnError!) { }
}

eval if defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    priv fn start_posix(cmd: Command) panic(SpawnError!) -> Child {
        var prep = Prepared()
        prep.fill(cmd)
        const wd: OsStr? = cmd.cwd
        var   dir        = OsStr::of("")
        if wd != null {
            dir = wd
        }

        var cwd = CPath(dir)

        var prog = CPath(cmd.program)
        if cwd.invalid() || prog.invalid() {
            cold::fail_spawn(cold::invalid_input())
        }

        var actions: posix_types::PosixSpawnFileActions
        var attr:    posix_types::PosixSpawnAttr
        var none:    posix_types::SigSet
        var pipe:    posix_types::SigSet
        unsafe {
            posix_libc::posix_spawn_file_actions_init(unsafe &actions)
            posix_libc::posix_spawnattr_init(unsafe &attr)
            posix_libc::sigemptyset(unsafe &none)
            posix_libc::sigemptyset(unsafe &pipe)
            posix_libc::sigaddset(unsafe &pipe, posix_misc::SIGPIPE)
            posix_libc::posix_spawnattr_setsigmask(unsafe &attr, unsafe &none)
            posix_libc::posix_spawnattr_setsigdefault(
                unsafe &attr,
                unsafe &pipe,
            )

            posix_libc::posix_spawnattr_setflags(
                unsafe &attr,
                posix_misc::POSIX_SPAWN_SETSIGMASK | posix_misc::POSIX_SPAWN_SETSIGDEF,
            )
        }

        var r: i32 = 0
        for var n: usize = 0; n < 3 && r == 0; ++n {
            if prep.fds[n] != -1 {
                r = unsafe posix_libc::posix_spawn_file_actions_adddup2(
                    unsafe &actions,
                    prep.fds[n],
                    n as i32,
                )
            }
        }

        if r == 0 && cmd.cwd != null {
            eval if defined!(__NetBSD__) {
                r = unsafe netbsd_libc::posix_spawn_file_actions_addchdir(
                    unsafe &actions,
                    cwd.c_ptr(),
                )
            } else if defined!(__FreeBSD__) {
                r = unsafe freebsd_libc::posix_spawn_file_actions_addchdir_np(
                    unsafe &actions,
                    cwd.c_ptr(),
                )
            } else {
                r = unsafe darwin_libc::posix_spawn_file_actions_addchdir_np(
                    unsafe &actions,
                    cwd.c_ptr(),
                )
            }
        }

        var pid: posix_types::PidT = 0
        if r == 0 {
            // posix_spawnp reads PATH and, without an env of its own, the environment
            var held = EnvLock()
            unsafe {
                var unsafe **envp = posix_libc::environ_block() as unsafe *const unsafe *c_char
                if prep.own_env {
                    envp = prep.env.array() as unsafe *const unsafe *c_char
                }

                r = posix_libc::posix_spawnp(
                    unsafe &pid,
                    prog.c_ptr(),
                    unsafe &actions,
                    unsafe &attr,
                    prep.argv.array() as unsafe *const unsafe *c_char,
                    envp,
                )
            }
        }

        unsafe {
            posix_libc::posix_spawn_file_actions_destroy(unsafe &actions)
            posix_libc::posix_spawnattr_destroy(unsafe &attr)
        }

        // posix_spawn returns the error number; errno is not set
        if r != 0 {
            cold::fail_spawn(r)
        }

        return Child(pid as u32, RawHandle { value: -1 })
    }

    priv fn close_owned_if(h: RawHandle) { }

    priv fn reap(pid: u32, handle: RawHandle, block: bool) panic(SpawnError!) -> ExitStatus? {
        var options: i32 = 0
        if !block {
            options = posix_misc::WNOHANG
        }

        loop {
            var status: i32 = 0
            const r = unsafe posix_libc::waitpid(
                pid as posix_types::PidT,
                unsafe &status,
                options,
            )

            if r == 0 {
                return null
            }

            if r != -1 {
                if posix_types::wifexited(status) {
                    return ExitStatus::Exited { code: posix_types::wexitstatus(status) }
                }

                return ExitStatus::Signaled { signal: posix_types::wtermsig(status) }
            }

            if cold::libc_code() == posix_errno::ECHILD {
                crash!("sys::process: the child was reaped outside its Child")
            }

            cold::spawn_errno_trap_intr()
        }
    }

    priv fn kill_child(pid: u32, handle: RawHandle) panic(SpawnError!) {
        if posix_libc::kill(pid as posix_types::PidT, posix_misc::SIGKILL) == -1
            && cold::libc_code() != posix_errno::ESRCH {
            cold::spawn_errno_trap()
        }
    }

    // The path from the kernel's process table, sized by a first call.
    priv fn exe_by_sysctl(mib: [const i32;]) panic(SpawnError!) -> OsString {
        loop {
            var size: usize = 0
            eval if defined!(__FreeBSD__) {
                if unsafe freebsd_libc::sysctl(
                    unsafe &mib[0],
                    mib.size() as u32,
                    &null,
                    unsafe &size,
                    &null,
                    0,
                ) == -1 {
                    cold::spawn_errno()
                }
            } else if defined!(__NetBSD__) {
                if unsafe netbsd_libc::sysctl(
                    unsafe &mib[0],
                    mib.size() as u32,
                    &null,
                    unsafe &size,
                    &null,
                    0,
                ) == -1 {
                    cold::spawn_errno()
                }
            }

            var buf      = [u8]::with_size(size + 1)
            var have     = size + 1
            var r:   i32 = -1
            eval if defined!(__FreeBSD__) {
                r = unsafe freebsd_libc::sysctl(
                    unsafe &mib[0],
                    mib.size() as u32,
                    unsafe (&buf[0] as unsafe *u8 as unsafe *void),
                    unsafe &have,
                    &null,
                    0,
                )
            } else if defined!(__NetBSD__) {
                r = unsafe netbsd_libc::sysctl(
                    unsafe &mib[0],
                    mib.size() as u32,
                    unsafe (&buf[0] as unsafe *u8 as unsafe *void),
                    unsafe &have,
                    &null,
                    0,
                )
            }

            if r == 0 {
                var view: [const u8;] = buf
                return OsString::from_c_bytes(view[0..have])
            }

            // ENOMEM: the path grew between the calls
            if cold::libc_code() != posix_errno::ENOMEM {
                cold::spawn_errno()
            }
        }
    }
}

eval if defined!(__APPLE__) {
    // the size first: a path may be longer than PATH_MAX
    priv fn exe_path_darwin() panic(SpawnError!) -> OsString {
        var size: u32 = 0
        unsafe darwin_libc::ns_get_executable_path(&null, unsafe &size)
        var buf = [u8]::with_size(size as usize + 1)
        if unsafe darwin_libc::ns_get_executable_path(
            unsafe (&buf[0] as unsafe *u8 as unsafe *c_char),
            unsafe &size,
        ) != 0 {
            cold::fail_spawn(posix_errno::ENAMETOOLONG)
        }

        // as Linux's /proc/self/exe is: no link and no ".." left in it
        var real? = unsafe fs::realpath_c(
            unsafe (&buf[0] as unsafe *u8 as unsafe *const c_char),
        )

        if real == null {
            cold::spawn_errno()
        }

        // the call above raised
        return unwrap!(real)
    }
}

eval if defined!(__FreeBSD__) {
    priv fn exe_path_freebsd() panic(SpawnError!) -> OsString {
        const mib: [i32; 4] = [
            freebsd_sysctl::CTL_KERN,
            freebsd_sysctl::KERN_PROC,
            freebsd_sysctl::KERN_PROC_PATHNAME,
            -1,
        ]

        return exe_by_sysctl(mib[0..4])
    }
}

eval if defined!(__NetBSD__) {
    priv fn exe_path_netbsd() panic(SpawnError!) -> OsString {
        const mib: [i32; 4] = [
            netbsd_sysctl::CTL_KERN,
            netbsd_sysctl::KERN_PROC_ARGS,
            -1,
            netbsd_sysctl::KERN_PROC_PATHNAME,
        ]

        return exe_by_sysctl(mib[0..4])
    }
}

eval if defined!(_WIN32) {
    // the module that made the process: GetModuleFileNameW's null
    priv inline fn this_module() -> win_types::HMODULE {
        return &null
    }

    priv fn close_owned(h: RawHandle) {
        unsafe win::CloseHandle(unsafe (h.value as usize as win_types::HANDLE))
    }

    priv fn close_owned_if(h: RawHandle) {
        if h.value != -1 {
            close_owned(h)
        }
    }

    // Appends `arg` to a command line so that CommandLineToArgvW, and the
    // C runtime's argv, read it back unchanged: Rust std's rule. Quoted
    // when empty or holding a space or tab; a run of backslashes is
    // doubled before a quote and before the closing quote, and a quote is
    // escaped.
    priv fn append_arg(@inout line: [u8], arg: [const u8;], force: bool) {
        var quote = force || arg.size() == 0
        for c in arg {
            if c == 0x20 || c == 0x09 {
                quote = true
            }
        }

        if quote {
            line.push(0x22)
        }

        var slashes: usize = 0
        for c in arg {
            if c == 0x5C {
                ++slashes
            } else {
                if c == 0x22 {
                    for var i: usize = 0; i <= slashes; ++i {
                        line.push(0x5C)
                    }
                }

                slashes = 0
            }

            line.push(c)
        }

        if quote {
            for var i: usize = 0; i < slashes; ++i {
                line.push(0x5C)
            }

            line.push(0x22)
        }
    }

    // Lowercase ASCII, for comparing extensions.
    priv fn lower(c: u8) -> u8 {
        if c >= 0x41 && c <= 0x5A {
            return c + 0x20
        }

        return c
    }

    priv fn ends_with(b: [const u8;], tail: string) -> bool {
        const t = tail.bytes()
        if b.size() < t.size() {
            return false
        }

        const at = b.size() - t.size()
        for var i: usize = 0; i < t.size(); ++i {
            if lower(b[at + i]) != t[i] {
                return false
            }
        }

        return true
    }

    // whether the last part of `b` has a dot
    priv fn has_extension(b: [const u8;]) -> bool {
        var i = b.size()
        while i > 0 {
            --i
            if b[i] == 0x2E {
                return true
            }

            if b[i] == 0x5C || b[i] == 0x2F {
                return false
            }
        }

        return false
    }

    // whether `path` names a file, not a directory
    priv fn is_file(path: [const u8;]) -> bool {
        var w = WPath(OsStr::from_bytes(path))
        if w.invalid() {
            return false
        }

        const attrs = unsafe win::GetFileAttributesW(unsafe w.c_ptr())
        return attrs != win_misc::INVALID_FILE_ATTRIBUTES
            && (attrs & winnt::FILE_ATTRIBUTE_DIRECTORY) == 0
    }

    // `base` with ".exe" when it has no extension and that file exists, else
    // `base` itself when it exists, else null
    priv fn exe_file(base: [const u8;]) -> OsString? {
        if !has_extension(base) {
            var withexe: [u8]
            for c in base {
                withexe.push(c)
            }

            for c in ".exe".bytes() {
                withexe.push(c)
            }

            if is_file(withexe) {
                return OsString::from_bytes(withexe)
            }
        }

        if is_file(base) {
            return OsString::from_bytes(base)
        }

        return null
    }

    // The file CreateProcessW runs: `program` itself when it holds a
    // separator or drive, else the first match in PATH. Never the current
    // directory unless PATH names it.
    priv fn find_program(program: [const u8;]) panic(SpawnError!) -> OsString {
        var direct = false
        for c in program {
            if c == 0x5C || c == 0x2F || c == 0x3A {
                direct = true
            }
        }

        if direct {
            var f: OsString? = exe_file(program)
            if f != null {
                return f
            }

            panic NotFound { code: winerror::ERROR_FILE_NOT_FOUND as i32 }
        }

        const path: OsString? = env::get(OsStr::of("PATH"))
        if path != null {
            const dirs        = path.bytes()
            var   part: usize = 0
            for var i: usize = 0; i <= dirs.size(); ++i {
                if i == dirs.size() || dirs[i] == 0x3B {
                    if i > part {
                        var joined: [u8]
                        for c in dirs[part..i] {
                            joined.push(c)
                        }

                        if joined[joined.size() - 1] != 0x5C {
                            joined.push(0x5C)
                        }

                        for c in program {
                            joined.push(c)
                        }

                        var f: OsString? = exe_file(joined)
                        if f != null {
                            return f
                        }
                    }

                    part = i + 1
                }
            }
        }

        panic NotFound { code: winerror::ERROR_FILE_NOT_FOUND as i32 }
    }

    // An inheritable copy of the handle `s` names for standard handle
    // `which`; null where this process has none (a GUI program). The copy
    // is closed when `owned` ends.
    priv fn std_source(s: Stdio, which: u32, @inout owned: [Handle]) panic(SpawnError!) -> win_types::HANDLE {
        const unsafe *cur                   = win::GetCurrentProcess()
        var          src: win_types::HANDLE = &null
        match s {
            case .Given(var handle) {
                src = unsafe (handle.value as usize as win_types::HANDLE)
            } case .Null {
                const unsafe *h = sys_start::null_handle(true)
                if h == win::invalid_handle_value() {
                    cold::spawn_invalid()
                }

                owned.push(
                    unsafe Handle::adopt(
                        RawHandle { value: unsafe (h as usize) as isize },
                    ),
                )

                return h
            } default {
                src = win::GetStdHandle(which)
            }
        }

        if src == &null || src == win::invalid_handle_value() {
            return &null
        }

        var dup: win_types::HANDLE = &null
        if unsafe win::DuplicateHandle(
            cur,
            src,
            cur,
            unsafe &dup,
            0,
            1,
            winnt::DUPLICATE_SAME_ACCESS,
        ) == 0 {
            cold::spawn_bool_trap()
        }

        owned.push(
            unsafe Handle::adopt(
                RawHandle { value: unsafe (dup as usize) as isize },
            ),
        )

        return dup
    }

    priv fn start_windows(cmd: Command) panic(SpawnError!) -> Child {
        const prog = find_program(cmd.program.bytes())
        if ends_with(prog.bytes(), ".bat") || ends_with(prog.bytes(), ".cmd") {
            cold::fail_spawn(winerror::ERROR_INVALID_PARAMETER as i32)
        }

        var line: [u8]
        if 0x22 in cmd.program.bytes() {
            cold::fail_spawn(winerror::ERROR_INVALID_PARAMETER as i32)
        }

        append_arg(&line, cmd.program.bytes(), true)
        for a in cmd.args {
            line.push(0x20)
            append_arg(&line, a.bytes(), false)
        }

        var   wline        = WPath(OsStr::from_bytes(line), true)
        var   wprog        = WPath(prog.as_os_str())
        const wd:   OsStr? = cmd.cwd
        var   dir_s        = OsStr::of(".")
        if wd != null {
            dir_s = wd
        }

        var wcwd = WPath(dir_s)

        // NAME=value units, each ended by a zero, then one more zero
        var block: [u16]
        var bad          = wline.invalid() || wprog.invalid() || wcwd.invalid()
        // a zero byte is bad input; bytes that are not WTF-8 are a bad name
        var bad_nul = (wline.invalid() && wline.nul())
            || (wprog.invalid() && wprog.nul())
            || (wcwd.invalid() && wcwd.nul())
        const envs: [const OsStr;]? = cmd.env
        if envs != null {
            const list: [const OsStr;] = envs
            for e in list {
                var w = WPath(e, true)
                bad     = bad || w.invalid()
                bad_nul = bad_nul || (w.invalid() && w.nul())
                const units = unsafe Slice<const u16>(
                    unsafe (w.c_ptr() as unsafe *const u16),
                    w.size() + 1,
                )

                for u in units {
                    block.push(u)
                }
            }

            block.push(0)
            if block.size() == 1 {
                block.push(0)
            }
        }

        if bad {
            cold::fail_spawn(
                if bad_nul => winerror::ERROR_INVALID_PARAMETER as i32
                else => winerror::ERROR_INVALID_NAME as i32,
            )
        }

        var owned: [Handle]
        var std:   [win_types::HANDLE; 3]
        std[0] = std_source(cmd.stdin, win_base::STD_INPUT_HANDLE, &owned)
        std[1] = std_source(cmd.stdout, win_base::STD_OUTPUT_HANDLE, &owned)
        std[2] = std_source(cmd.stderr, win_base::STD_ERROR_HANDLE, &owned)

        // the handle list: only these reach the child, whatever else is inheritable
        var inherit: [win_types::HANDLE]
        for var i: usize = 0; i < 3; ++i {
            if std[i] != &null {
                inherit.push(std[i])
            }
        }

        var si: win_types::STARTUPINFOEXW
        si.StartupInfo.cb         = sizeof win_types::STARTUPINFOEXW as u32
        si.StartupInfo.dwFlags    = win_base::STARTF_USESTDHANDLES
        si.StartupInfo.hStdInput  = std[0]
        si.StartupInfo.hStdOutput = std[1]
        si.StartupInfo.hStdError  = std[2]

        var attrs: [u8]
        var flags       = win_base::CREATE_UNICODE_ENVIRONMENT
        if inherit.size() != 0 {
            var size: win_types::SIZE_T = 0
            unsafe win::InitializeProcThreadAttributeList(
                &null,
                1,
                0,
                unsafe &size,
            )

            attrs = [u8]::with_size(size as usize)
            const unsafe *al = unsafe (&attrs[0] as unsafe *u8 as unsafe *win_types::PROC_THREAD_ATTRIBUTE_LIST)
            if unsafe win::InitializeProcThreadAttributeList(
                al,
                1,
                0,
                unsafe &size,
            ) == 0 {
                cold::spawn_bool()
            }

            si.lpAttributeList = al
            if unsafe win::UpdateProcThreadAttribute(
                al,
                0,
                win_base::PROC_THREAD_ATTRIBUTE_HANDLE_LIST,
                unsafe (&inherit[0] as unsafe *win_types::HANDLE as unsafe *void),
                (inherit.size() * sizeof win_types::HANDLE) as win_types::SIZE_T,
                &null,
                &null,
            ) == 0 {
                const code = cold::win_code()
                unsafe win::DeleteProcThreadAttributeList(al)
                cold::fail_spawn(code)
            }

            flags = flags | win_base::EXTENDED_STARTUPINFO_PRESENT
        }

        var env: unsafe *void = &null
        if cmd.env != null {
            env = unsafe (&block[0] as unsafe *u16 as unsafe *void)
        }

        var dir: unsafe *const c_wchar = &null
        if cmd.cwd != null {
            dir = unsafe wcwd.c_ptr()
        }

        var pi: win_types::PROCESS_INFORMATION
        const ok = unsafe win::CreateProcessW(
            wprog.c_ptr(),
            wline.c_ptr() as unsafe *c_wchar,
            &null,
            &null,
            (inherit.size() != 0) as i32,
            flags,
            env,
            dir,
            unsafe (&si as unsafe *win_types::STARTUPINFOEXW as unsafe *win_types::STARTUPINFOW),
            unsafe &pi,
        )

        const code = cold::win_code()
        if inherit.size() != 0 {
            unsafe win::DeleteProcThreadAttributeList(si.lpAttributeList)
        }

        if ok == 0 {
            cold::fail_spawn(code)
        }

        unsafe win::CloseHandle(pi.hThread)
        return Child(
            pi.dwProcessId,
            RawHandle { value: unsafe (pi.hProcess as usize) as isize },
        )
    }

    priv fn reap(pid: u32, handle: RawHandle, block: bool) panic(SpawnError!) -> ExitStatus? {
        const unsafe *h        = unsafe (handle.value as usize as win_types::HANDLE)
        var          wait: u32 = 0
        if block {
            wait = win_base::INFINITE
        }

        const r = win::WaitForSingleObject(h, wait)
        if r == win_base::WAIT_FAILED {
            cold::spawn_sentinel_trap()
        }

        if r != win_base::WAIT_OBJECT_0 {
            return null
        }

        var code: win_types::DWORD = 0
        if unsafe win::GetExitCodeProcess(h, unsafe &code) == 0 {
            cold::spawn_bool_trap()
        }

        return ExitStatus::Exited { code: code as i32 }
    }

    // TerminateProcess on a process that has ended fails with
    // ERROR_ACCESS_DENIED: not an error here
    priv fn kill_child(pid: u32, handle: RawHandle) panic(SpawnError!) {
        const unsafe *h = unsafe (handle.value as usize as win_types::HANDLE)
        if win::TerminateProcess(h, 1) == 0 {
            const code                   = cold::win_code()
            var   exit: win_types::DWORD = 0
            if unsafe win::GetExitCodeProcess(h, unsafe &exit) != 0
                && exit != win_minwinbase::STILL_ACTIVE {
                return
            }

            cold::fail_spawn(code)
        }
    }
}
