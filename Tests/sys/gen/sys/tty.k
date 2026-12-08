/// Terminals.

import module::handle::RawHandle

const UEFI_CON_IN: isize = 0
const UEFI_CON_OUT: isize = 1

/// Whether `h` is a terminal.
//@ posix:   isatty(h) => r == 1
//@ windows: GetConsoleMode(h, out) => true
//@ uefi:    => h.value == UEFI_CON_OUT || h.value == UEFI_CON_IN
//@ else:    => h.value <= 2
//@ on any => false
pub fn is_terminal(h: RawHandle) -> bool
