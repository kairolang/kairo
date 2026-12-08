/// --- The Kairo Project --------------------------- Lib/sys/signal.k --- ///
///
///   sys::signal: the asynchronous notifications a process receives. This
///   module sets what one does (its default, or nothing) and sends one to
///   the process itself. Windows has only the console events: Interrupt is
///   Ctrl+C and Quit is Ctrl+Break, and the other signals do not exist
///   there, which `number` says.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import module::error::*
import module::cold

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    import os::posix::libc as posix_libc
    import os::posix::types as posix_types
    import os::posix::misc as posix_misc
}
eval if defined!(__linux__) {
    import os::linux::libc as linux_libc
}
eval if defined!(_WIN32) {
    import os::windows::sys as win
    import os::windows::misc as win_misc
    import os::windows::winerror_error as winerror
}

/// The signals a program names.
pub enum Signal derives u8 {
    Interrupt,
    Quit,
    Terminate,
    Hangup,
    User1,
    User2,
    Child,
    Pipe,
    WindowChange,
    Alarm,
}

/// The OS's number for `s`, or null when this OS has no such signal.
pub fn number(s: Signal) -> i32? {
    eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
        if s == Signal::Interrupt { return posix_misc::SIGINT }
        if s == Signal::Quit { return posix_misc::SIGQUIT }
        if s == Signal::Terminate { return posix_misc::SIGTERM }
        if s == Signal::Hangup { return posix_misc::SIGHUP }
        if s == Signal::User1 { return posix_misc::SIGUSR1 }
        if s == Signal::User2 { return posix_misc::SIGUSR2 }
        if s == Signal::Child { return posix_misc::SIGCHLD }
        if s == Signal::Pipe { return posix_misc::SIGPIPE }
        if s == Signal::WindowChange { return posix_misc::SIGWINCH }
        return posix_misc::SIGALRM
    } else if defined!(_WIN32) {
        if s == Signal::Interrupt { return win_misc::CTRL_C_EVENT as i32 }
        if s == Signal::Quit { return win_misc::CTRL_BREAK_EVENT as i32 }
        return null
    } else {
        return null
    }
}

/// Gives `s` back its default action. A signal this OS does not have
/// raises `Unsupported`; `number` tells first.
//@ posix, windows: hand
pub fn reset(s: Signal) panic(SpawnError!)

/// Makes the process ignore `s`. A signal this OS does not have raises
/// `Unsupported`.
//@ posix, windows: hand
pub fn ignore(s: Signal) panic(SpawnError!)

/// Sends `s` to this process. A signal this OS does not have raises
/// `Unsupported`.
//@ posix, windows: hand
pub fn raise(s: Signal) panic(SpawnError!)

// --- by hand ----------------------------------------------------------------

eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    priv fn set_action(s: Signal, handler: posix_types::SigHandler) panic(SpawnError!) {
        const n? = number(s)
        if n == null { panic Unsupported { code: 0 } }
        var act: posix_types::Sigaction
        unsafe posix_libc::sigemptyset(unsafe &act.sa_mask)
        act.sa_flags = 0
        eval if defined!(__linux__) {
            unsafe linux_libc::sigaction_set_handler(unsafe &act, handler)
        } else {
            unsafe posix_libc::sigaction_set_handler(unsafe &act, handler)
        }
        if unsafe posix_libc::sigaction(n, unsafe &act, &null) == -1 { cold::spawn_errno() }
    }

    priv fn reset_posix(s: Signal) panic(SpawnError!) {
        set_action(s, posix_libc::sig_dfl())
    }

    priv fn ignore_posix(s: Signal) panic(SpawnError!) {
        set_action(s, posix_libc::sig_ign())
    }

    priv fn raise_posix(s: Signal) panic(SpawnError!) {
        const n? = number(s)
        if n == null { panic Unsupported { code: 0 } }
        if posix_libc::raise(n) != 0 { cold::spawn_errno() }
    }
}

eval if defined!(_WIN32) {
    // Only Ctrl+C can be turned off and on for a process: a null handler
    // with TRUE ignores it, with FALSE restores it.
    priv fn set_ctrl_c(s: Signal, off: i32) panic(SpawnError!) {
        if s != Signal::Interrupt { panic Unsupported { code: winerror::ERROR_NOT_SUPPORTED as i32 } }
        if unsafe win::SetConsoleCtrlHandler(&null, off) == 0 { cold::spawn_bool() }
    }

    priv fn reset_windows(s: Signal) panic(SpawnError!) {
        set_ctrl_c(s, 0)
    }

    priv fn ignore_windows(s: Signal) panic(SpawnError!) {
        set_ctrl_c(s, 1)
    }

    priv fn raise_windows(s: Signal) panic(SpawnError!) {
        const n? = number(s)
        if n == null { panic Unsupported { code: winerror::ERROR_NOT_SUPPORTED as i32 } }
        if win::GenerateConsoleCtrlEvent(n as u32, 0) == 0 { cold::spawn_bool() }
    }
}
