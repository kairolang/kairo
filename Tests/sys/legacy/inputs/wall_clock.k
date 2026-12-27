// sys's wall clock with no operating system (no RUN line: the
// legacy/wall_clock_*_run.k and uefi/wall_clock_*_run.k tests build it).
// QEMU's clock starts at 2027-03-04 05:06:07 and runs on, so a date is right
// up to five minutes past it: the firmware's start and a loaded host.
// -DSTATED: the program states the time first, which the clock never
//   replaces, and a counter rate stated after that moves no date.
// -DBADZONE: a zone no place has. -DEBS: the first reading is after ExitBootServices.
// -DTHREADS: two threads make the first reading together

import sys::standin::clock
import sys::time

eval if defined!(EBS) {
    import os::uefi::image as uefi_image
}

eval if defined!(THREADS) {
    import sys::osthread
}

ffi "c" fn os_rt_say(msg: unsafe *const u8, len: usize)

eval SECOND: i64 = 1000000000

// 2027-03-04 05:06:07 UTC
eval START: i64 = 1804136767

fn say(const s: string) {
    var line = s.copy()
    line.push_string("\n")
    unsafe os_rt_say(line.data() as unsafe *const u8, line.size())
}

// a date as a word: right, unknown, or what it is
fn word(ns: i64?, start: i64) -> string {
    if ns == null {
        return "not known"
    }

    const past = ns - start * SECOND
    return if past >= 0 && past < 300 * SECOND => string("right") else => f"wrong: {ns / SECOND}"
}

eval if defined!(THREADS) {
    static waiting: u32      = 0
    static seen:    [i64; 2]

    fn first(arg: unsafe *void) {
        const k = unsafe (arg as usize)
        __builtin_atomic_fetch_add(&waiting, 1, MemoryOrder::AcqRel)
        while __builtin_atomic_load(&waiting, MemoryOrder::Acquire) != 2 {
            osthread::yield_now()
        }

        seen[k] = clock::wall_clock_ns() ?? 0
    }

    fn together() {
        try {
            var a = unsafe osthread::create(
                first,
                unsafe (0 as usize as unsafe *void),
                osthread::Options {},
            )

            var b = unsafe osthread::create(
                first,
                unsafe (1 as usize as unsafe *void),
                osthread::Options {},
            )

            osthread::join(a)
            osthread::join(b)
        } catch {
            say("no threads")
        }

        const apart = seen[0] - seen[1]
        say(
            f"two threads: {word(seen[0], START)} and {word(seen[1], START)}, together {apart < SECOND && -apart < SECOND}",
        )
    }
}

fn main() -> i32 {
    eval if defined!(EBS) {
        uefi_image::exit_boot_services()
    }

    eval if defined!(THREADS) {
        together()
    }

    var start = START
    eval if defined!(STATED) {
        // 2030-01-01 00:00:00 UTC
        start = 1893456000
        clock::set_wall_ns(start * SECOND)
    }

    const a? = clock::wall_clock_ns()
    say(f"date: {word(a, start)}")
    time::sleep_ns(200000000)
    const b? = clock::wall_clock_ns()
    if a != null && b != null {
        say(f"goes on: {b - a >= 200000000 && b - a < 30 * SECOND}")
        const w = time::wall_ns() ?? 0
        say(f"wall_ns: {w >= b && w - b < 30 * SECOND}")
    }

    eval if defined!(STATED) {
        // the counter's time halves here, by a tenth of a second at least
        const before = time::wall_ns() ?? 0
        clock::set_counter_hz(clock::counter_rate() * 2)
        if (time::wall_ns() ?? 0) < before {
            say("the counter's rate moved the date")
        }
    }

    eval if defined!(BADZONE) {
        clock::set_wall_zone(-1441)
    }

    // the clock's 05:06:07 in New York in winter is 10:06:07 UTC; a time the
    // program stated is UTC, so no zone moves it
    eval if defined!(STATED) {
        const hour: i64 = 0
    } else {
        const hour: i64 = 3600
    }

    clock::set_wall_zone(-300)
    say(f"at -300: {word(time::wall_ns(), start + 5 * hour)}")
    clock::set_wall_zone(60)
    say(f"at 60: {word(time::wall_ns(), start - hour)}")
    say("wall clock done")
    eval if defined!(__UEFI__) {
        // the runner ends the run at the line above
        loop { }
    } else {
        return 0
    }
}
