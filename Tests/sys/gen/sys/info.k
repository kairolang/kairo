/// Facts about the machine.

/// The size of a page of memory, in bytes.
//@ posix: getpagesize()
//@ else:  => 4096
//@ once
pub inline fn page_size() -> usize
