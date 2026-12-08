/// --- The Kairo Project ------------------ Lib/sys/standin/console.k --- ///
///
///   The console of a target with no operating system: two hooks the
///   target's own code installs before it reads or writes. Until then output
///   is discarded and input is at its end, so a program written for a hosted
///   target runs unchanged and silently.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

priv fn no_input(slot: isize, buf: unsafe *u8, size: usize) -> usize {
    return 0
}

priv fn discard(slot: isize, bytes: unsafe *const u8, size: usize) -> usize {
    return size
}

priv static read_hook:  fn(isize, unsafe *u8, usize) -> usize       = no_input
priv static write_hook: fn(isize, unsafe *const u8, usize) -> usize = discard

/// Installs the console of this target. `read` fills up to `size` bytes at
/// the pointer and returns how many (0: no more input); `write` takes
/// `size` bytes and returns how many it took. `slot` is the handle's value:
/// 0 input, 1 output, 2 errors.
pub fn set_console(read:  fn(isize, unsafe *u8, usize) -> usize,
                   write: fn(isize, unsafe *const u8, usize) -> usize) {
    read_hook  = read
    write_hook = write
}

/// Reads from console `slot` into `buf`; returns the bytes read, 0 at the
/// end of input.
pub fn console_read(slot: isize, @inout buf: [u8;]) -> usize {
    if buf.size() == 0 {
        return 0
    }

    return read_hook(slot, unsafe &buf[0], buf.size())
}

/// Writes `bytes` to console `slot`; returns the bytes taken.
pub fn console_write(slot: isize, bytes: [const u8;]) -> usize {
    if bytes.size() == 0 {
        return 0
    }

    return write_hook(slot, unsafe &bytes[0], bytes.size())
}
