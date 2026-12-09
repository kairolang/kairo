/// --- The Kairo Project --------------------- Lib/sys/standin/sock.k --- ///
///
///   What `sys::poll` sees of a socket on UEFI. Every socket record starts
///   with a `Head`, and a socket's `RawHandle` is the record's address with
///   bit 1 set (a console slot is 0 to 2, a pipe end is odd, a firmware
///   file is aligned with bit 1 clear), so poll tells a socket by its value
///   and drives it through `step` without importing `sys::net`, which owns
///   the record.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import module::cold
import module::handle
import os::arch::thread as arch_thread
import os::uefi::uefibasetype as efi_base
import os::uefi::uefispec as efi_spec

/// The address family numbers a UEFI `OsAddr` carries (the firmware has
/// none): Linux's.
pub eval AF_UNIX:  i32 = 1
pub eval AF_INET:  i32 = 2
pub eval AF_INET6: i32 = 10

/// `step` answers this when the operation has not finished yet.
pub eval WAIT: isize = -0x40000000

/// What one `step` call is.
pub eval RECV:    u8 = 0
pub eval SEND:    u8 = 1
pub eval ACCEPT:  u8 = 2
pub eval CONNECT: u8 = 3

/// A try at one operation, never waiting. `at` and `n` are the caller's
/// buffer (an accept's is the room for the peer's address in the OS's form,
/// and `*alen` gets its length). The answer is the bytes done (an accept's
/// peer length, a connect's 0), WAIT while the operation is under way, or
/// the failure's code negated. A finished accept leaves its new socket's
/// handle in `*sock`. A try that is repeated with the same `what` carries on
/// the operation the first one started, whatever buffer it is given: the
/// record owns the bytes in flight.
pub struct Head {
    pub var step: fn(unsafe *Head, u8, unsafe *u8, usize, unsafe *u32, unsafe *isize) -> isize
    /// The events that signal the read side (a receive or an accept) and the
    /// write side (a send or a connect) when its operation finishes; null
    /// while none is in flight.
    pub var events: [unsafe *void; 2]
    /// Closes the socket and frees its record, ignoring what the firmware
    /// says: for an accepted socket nobody took.
    pub var drop: fn(unsafe *Head)
}

/// Whether handle value `h` is a socket.
pub inline fn is_sock(h: isize) -> bool {
    return h > 2 && (h & 3) == 2
}

/// The record's head of socket handle `h`.
pub inline fn head_of(h: isize) -> unsafe *Head {
    return unsafe ((((h & ~(3 as isize)) as usize)) as unsafe *Head)
}

/// Waits until one of the `n` events (at most 32) is signaled or `timeout_ns`
/// passes (0: no limit), and answers false for the time passing. With
/// threads running it yields once and answers true instead, whatever
/// happened: a wait inside the firmware would keep every other thread off the
/// core, so the caller loops over its own state and clock. An event that
/// returns here is no longer signaled; a caller decides by what the firmware
/// wrote into its token, not by the event.
pub fn wait_events(evs: unsafe *unsafe *void, n: usize, timeout_ns: u64) -> bool {
    if arch_thread::PRESENT && arch_thread::started() {
        arch_thread::yield_now()
        return true
    }

    const unsafe *bs = handle::efi_boot()
    if bs == &null {
        return true
    }

    var list:  [unsafe *void; 33]
    var count: usize              = 0
    for var i: usize = 0; i < n; ++i {
        unsafe {
            list[count] = *(evs + i)
        }

        ++count
    }

    var timer: unsafe *void = &null
    if timeout_ns != 0 {
        const unsafe **tp                      = unsafe &timer
        var          r:   efi_base::EFI_STATUS = 0
        cold::firmware(
            fn ()|bs, tp, *r| {
                *r = unsafe bs->CreateEvent(
                    efi_spec::EVT_TIMER,
                    0,
                    &null,
                    &null,
                    tp,
                )
            },
        )

        if (r as isize) >= 0 {
            // the firmware counts 100 ns units
            const ticks: u64 = if timeout_ns < 100 => 1 else => timeout_ns / 100
            cold::firmware(
                fn ()|bs, timer, ticks, *r| {
                    *r = unsafe bs->SetTimer(
                        timer,
                        efi_spec::TimerRelative,
                        ticks,
                    )
                },
            )

            list[count] = timer
            ++count
        } else {
            timer = &null
        }
    }

    var got = true
    if count != 0 {
        var          at:  cold::EfiUintn = 0
        const unsafe *ip                 = unsafe &at
        const unsafe **lp                = unsafe &list[0]
        const        cn                  = count as cold::EfiUintn
        cold::firmware(
            fn ()|bs, cn, lp, ip| {
                unsafe bs->WaitForEvent(cn, lp, ip)
            },
        )

        // the timer is the last of the list when there is one
        got = !(timer != &null && at as usize == count - 1)
    }

    if timer != &null {
        cold::firmware(
            fn ()|bs, timer| {
                unsafe bs->SetTimer(timer, efi_spec::TimerCancel, 0)
                unsafe bs->CloseEvent(timer)
            },
        )
    }

    return got
}
