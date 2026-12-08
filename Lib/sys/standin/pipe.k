/// --- The Kairo Project --------------------- Lib/sys/standin/pipe.k --- ///
///
///   The pipe of a target with no operating system: a ring buffer in one
///   heap block that both ends share. The block's address with bit 0 set
///   names the read end, with bits 0 and 1 set the write end; a console slot
///   (0 to 2) and a firmware file pointer (aligned) are never odd past 2, so
///   a handle tells which it is by its value alone.
///
///   Nothing here waits: a read of an empty pipe whose writer is open, or a
///   write to a full one, answers WOULD_BLOCK, since on these targets no
///   other program could fill or drain the pipe while the caller waited.
///
///   The ring takes no lock: sys runs on one thread on these targets until
///   osthread exists there, and then the ends need sync's lock.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import builtin::alloc_raw::alloc_raw
import builtin::alloc_raw::free_raw

/// What `pipe_read` and `pipe_write` answer instead of a count.
pub eval WOULD_BLOCK: isize = -1
pub eval BROKEN_PIPE: isize = -2

// bytes the ring holds: a page, small enough for a 16-bit image's heap
priv eval CAPACITY:   usize = 4096
priv eval READ_OPEN:  u32   = 1
priv eval WRITE_OPEN: u32   = 2

priv struct Ring {
    var head: usize // the next byte to read
    var held: usize // bytes waiting
    var ends: u32   // READ_OPEN | WRITE_OPEN while each is open
}

priv eval BLOCK: usize = sizeof Ring + CAPACITY

/// Whether handle value `h` is a pipe end.
pub inline fn is_pipe(h: isize) -> bool {
    return h > 2 && (h & 1) != 0
}

priv inline fn ring_of(h: isize) -> unsafe *Ring {
    return unsafe ((h & ~(3 as isize)) as usize as unsafe *Ring)
}

priv inline fn bytes_of(r: unsafe *Ring) -> unsafe *u8 {
    return unsafe ((r as unsafe *u8) + sizeof Ring)
}

/// A new pipe: its read end; the write end is that value plus 2. 0 when
/// the heap has no room.
pub fn pipe_new() -> isize {
    const unsafe *p = alloc_raw(BLOCK, 8)
    if p == &null {
        return 0
    }

    const unsafe *r = unsafe (p as unsafe *Ring)
    unsafe {
        r->head = 0
        r->held = 0
        r->ends = READ_OPEN | WRITE_OPEN
    }

    return unsafe ((p as usize) as isize) | 1
}

/// Takes up to `buf.size()` bytes from the pipe of read end `h`: the count,
/// 0 when it is empty and its write end is closed, or WOULD_BLOCK.
pub fn pipe_read(h: isize, @inout buf: [u8;]) -> isize {
    const unsafe *r = ring_of(h)
    if buf.size() == 0 {
        return 0
    }

    unsafe {
        if r->held == 0 {
            if (r->ends & WRITE_OPEN) == 0 {
                return 0
            }

            return WOULD_BLOCK
        }

        const unsafe *bytes       = bytes_of(r)
        var          n:     usize = 0
        while n < buf.size() && r->held != 0 {
            buf[n]  = *(bytes + r->head)
            r->head = (r->head + 1) % CAPACITY
            r->held -= 1
            ++n
        }

        return n as isize
    }
}

/// Puts up to `data.size()` bytes in the pipe of write end `h`: the count,
/// WOULD_BLOCK when it is full, BROKEN_PIPE when its read end is closed.
pub fn pipe_write(h: isize, data: [const u8;]) -> isize {
    const unsafe *r = ring_of(h)
    unsafe {
        if (r->ends & READ_OPEN) == 0 {
            return BROKEN_PIPE
        }

        if data.size() == 0 {
            return 0
        }

        if r->held == CAPACITY {
            return WOULD_BLOCK
        }

        const unsafe *bytes       = bytes_of(r)
        var          n:     usize = 0
        while n < data.size() && r->held != CAPACITY {
            *(bytes + (r->head + r->held) % CAPACITY) = data[n]
            r->held += 1
            ++n
        }

        return n as isize
    }
}

/// Closes pipe end `h`; the block goes back to the heap with the second.
pub fn pipe_close(h: isize) {
    const unsafe *r = ring_of(h)
    unsafe {
        r->ends = r->ends & ~(if (h & 2) != 0 => WRITE_OPEN else => READ_OPEN)
        if r->ends == 0 {
            free_raw(r as unsafe *u8, BLOCK, 8)
        }
    }
}
