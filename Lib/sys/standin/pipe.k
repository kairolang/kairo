/// --- The Kairo Project --------------------- Lib/sys/standin/pipe.k --- ///
///
///   The pipe of a target with no operating system, and of WASI, which has
///   no call that makes one: a ring buffer in one heap block that both ends
///   share. Bit 0 set names a pipe end, bit 1 set as well its write end.
///   With no OS the rest is the block's address; a console slot (0 to 2) and
///   a firmware file pointer (aligned) are never odd past 2. On WASI a
///   handle is otherwise a file descriptor, a C int of wasi-libc's that is
///   often odd but never negative, so there a pipe end is negative: the
///   sign bit over the block's address halved. The block is 8-aligned, so
///   the address halved is 4-aligned and below 2^31, and it ends below
///   4 GiB, so no end is -1, a handle's "none". Either way a handle tells
///   which it is by its value alone.
///
///   Nothing here waits: a read of an empty pipe whose writer is open, or a
///   write to a full one, answers WOULD_BLOCK, since on these targets no
///   other program could fill or drain the pipe while the caller waited.
///
///   Each end's calls take the ring's own lock (sync's lock), since
///   threads on these targets may use the two ends at once; a WASI program
///   without wasi-threads has one thread, and the lock never waits there.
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
import module::sync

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
    var word: u32   // the ring's lock
}

// The lock of ring `r`.
priv inline fn word_of(r: unsafe *Ring) -> *u32 {
    const unsafe *w = unsafe &r->word
    return unsafe (w as *u32)
}

priv eval BLOCK: usize = sizeof Ring + CAPACITY

/// Whether handle value `h` is a pipe end.
pub inline fn is_pipe(h: isize) -> bool {
    eval if defined!(__wasi__) {
        return h < -1 && (h & 1) != 0
    }

    return h > 2 && (h & 1) != 0
}

priv inline fn ring_of(h: isize) -> unsafe *Ring {
    eval if defined!(__wasi__) {
        return unsafe ((((h as usize) & 0x7FFFFFFC) << 1) as unsafe *Ring)
    }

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
        r->word = 0
    }

    eval if defined!(__wasi__) {
        return unsafe ((((p as usize) >> 1) | 0x80000001) as isize)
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

    sync::lock(word_of(r))
    var n: isize = 0
    unsafe {
        if r->held == 0 {
            n = if (r->ends & WRITE_OPEN) == 0 => 0 else => WOULD_BLOCK
        } else {
            const unsafe *bytes       = bytes_of(r)
            var          k:     usize = 0
            while k < buf.size() && r->held != 0 {
                buf[k]  = *(bytes + r->head)
                r->head = (r->head + 1) % CAPACITY
                r->held -= 1
                ++k
            }

            n = k as isize
        }
    }

    sync::unlock(word_of(r))
    return n
}

/// Puts up to `data.size()` bytes in the pipe of write end `h`: the count,
/// WOULD_BLOCK when it is full, BROKEN_PIPE when its read end is closed.
pub fn pipe_write(h: isize, data: [const u8;]) -> isize {
    const unsafe *r = ring_of(h)
    sync::lock(word_of(r))
    var n: isize = 0
    unsafe {
        if (r->ends & READ_OPEN) == 0 {
            n = BROKEN_PIPE
        } else if data.size() != 0 && r->held == CAPACITY {
            n = WOULD_BLOCK
        } else {
            const unsafe *bytes       = bytes_of(r)
            var          k:     usize = 0
            while k < data.size() && r->held != CAPACITY {
                *(bytes + (r->head + r->held) % CAPACITY) = data[k]
                r->held += 1
                ++k
            }

            n = k as isize
        }
    }

    sync::unlock(word_of(r))
    return n
}

/// Closes pipe end `h`; the block goes back to the heap with the second.
pub fn pipe_close(h: isize) {
    const unsafe *r = ring_of(h)
    sync::lock(word_of(r))
    var last = false
    unsafe {
        r->ends = r->ends & ~(if (h & 2) != 0 => WRITE_OPEN else => READ_OPEN)
        last    = r->ends == 0
    }

    sync::unlock(word_of(r))
    // the other end is closed too: no one else can reach the block
    if last {
        unsafe free_raw(r as unsafe *u8, BLOCK, 8)
    }
}
