// Console reads smaller than what is typed (no RUN line: the
// read_pieces_*.k tests here and in ../../uefi build it). Each part prints a
// mark, at which the runner types, and then the bytes its reads gave and how
// many reads that took.
// -DTHREADS: two threads read the same line, and a third writes while both
// wait. -DLONG: a line longer than the console keeps

import sys::handle
import sys::tty

eval if defined!(THREADS) {
    import sys::osthread
    import sys::time
}

static got:  [u8; 2048]
static size: usize      = 0

fn put(text: [const u8;]) {
    try {
        tty::write_text(handle::stdout(), text)
    } catch { }
}

fn say(const s: string) {
    put(unsafe Slice<const u8>(s.data() as unsafe *const u8, s.size()))
}

// reads `piece` bytes at a time until `last`, the end of the input, or 2000 bytes
fn read_to(last: u8, piece: usize) -> usize {
    var buf:   [u8; 8]
    var reads: usize   = 0
    size = 0
    try {
        while size < 2000 {
            var   view: [u8;] = buf[0..piece]
            const n           = handle::read(handle::stdin(), &view)
            ++reads
            for var i: usize = 0; i < n; ++i {
                got[size] = buf[i]
                ++size
            }

            if n == 0 || got[size - 1] == last {
                break
            }
        }
    } catch {
        put(b"failed ")
    }

    return reads
}

// the bytes read in hexadecimal, and the count of reads
fn show(reads: usize) {
    const digits         = b"0123456789abcdef"
    var   cell:  [u8; 3] = [0, 0, 0x20]
    put(b"[")
    for var i: usize = 0; i < size; ++i {
        cell[0] = digits[(got[i] >> 4) as usize]
        cell[1] = digits[(got[i] & 15) as usize]
        put(cell[0..3])
    }

    say(f"] in {reads}\n")
}

eval if defined!(THREADS) {
    static bytes: u32 = 0
    static total: u32 = 0

    // three bytes of the line, one at a time
    fn half(arg: unsafe *void) {
        var buf: [u8; 1]
        try {
            for var i: u32 = 0; i < 3; ++i {
                var   view: [u8;] = buf[0..1]
                const n           = handle::read(handle::stdin(), &view)
                __builtin_atomic_fetch_add(
                    &bytes,
                    n as u32,
                    MemoryOrder::AcqRel,
                )

                __builtin_atomic_fetch_add(
                    &total,
                    buf[0] as u32,
                    MemoryOrder::AcqRel,
                )
            }
        } catch { }
    }

    fn main() -> i32 {
        try {
            var a = unsafe osthread::create(half, &null, osthread::Options {})
            var b = unsafe osthread::create(half, &null, osthread::Options {})
            // both are at the keyboard by the end of this
            time::sleep_ns(300000000)
            put(b"written while they wait> ")
            osthread::join(a)
            osthread::join(b)
        } catch {
            put(b"no threads\n")
        }

        // "abcde" and its newline
        say(
            f"{bytes} bytes, all of the line: {total == 97 + 98 + 99 + 100 + 101 + 10}\n",
        )

        put(b"pieces done\n")
        return 0
    }
} else if defined!(LONG) {
    fn main() -> i32 {
        put(b"long> ")
        const reads = read_to(0x0A, 7)
        // the line keeps its start and its newline
        say(
            f"\nkept {size}, reads {reads}, starts {got[0]} ends {got[size - 2]} {got[size - 1]}\n",
        )

        put(b"next> ")
        show(read_to(0x0A, 1))
        put(b"pieces done\n")
        return 0
    }
} else {
    fn main() -> i32 {
        try {
            var none: [u8;] = got[0..0]
            say(f"nothing asked: {handle::read(handle::stdin(), &none)}\n")
        } catch { }

        put(b"one> ")
        show(read_to(0x0A, 1))
        put(b"three> ")
        show(read_to(0x0A, 3))
        put(b"back> ")
        show(read_to(0x0A, 1))
        put(b"two> ")
        show(read_to(0x0A, 1))
        show(read_to(0x0A, 2))
        put(b"wide> ")
        show(read_to(0x0A, 1))
        try {
            var m = tty::enter_raw(handle::stdin())
            put(b"raw> ")
            const reads = read_to(0x41, 1)
            tty::restore(handle::stdin(), m)
            show(reads)
        } catch { }

        put(b"pieces done\n")
        return 0
    }
}
