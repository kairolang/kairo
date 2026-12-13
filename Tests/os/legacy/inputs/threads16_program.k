// Shared by the 16-bit thread run tests (no RUN line): sys::osthread and
// sys::sync in a 16-bit BIOS program, whose thread stacks lie under 64 KiB
// (real mode's interrupts push at SS:SP with a 16-bit SP), so each is
// small. inputs/threads_smp.c names the core a thread runs on as the
// processor reports it. -D picks the case; each prints its lines through
// the runtime's console and "t16: done".
//   SPREAD   6 threads on the smallest stack, 1 KiB, each do 40 rounds of
//            work and note the core of each round, sleeping 2 ms after
//            every tenth, then sleep 2 ms rounds, uncounted, noting the
//            core each wakes on, until every online core was noted or 2 s
//            passed; main waits on a counter they wake it through
//   BIOS     4 threads, on whatever core runs them, yield and call int 1Ah
//            (the tick count) and int 10h (the video mode) 300 times each:
//            every call runs alone on the boot core, and each returns what
//            it returns to main
//   MANY     up to 32 threads on 1 KiB stacks, each waiting for main's
//            word, until a create fails: how many the memory under 64
//            KiB holds (between .bss and main's stack, and past the image)
//   EXIT     (with inputs/threads16_state.c) a thread runs, then the
//            scheduler ends as when main returns: the IVT and the boot
//            core's local APIC are as the BIOS had them, and its timer runs
//   OVERFLOW a thread on a 1 KiB stack recurses through 512-byte frames:
//            its stack's canary catches it

import os::legacy::int10
import os::legacy::int1a
import sys::osthread
import sys::sync
import sys::time

ffi "c" {
    fn os_rt_say(msg: *const u8, len: usize)
    fn threads_apic_id() -> u32
    fn os_thread_cores() -> u32
}

eval if defined!(EXIT) {
    ffi "c" {
        fn threads16_state_save()
        fn threads16_state_diff() -> i32
        fn os_thread_shutdown()
    }

    import os::legacy::int1a
}

fn say(s: string) {
    var t = s + "\n"
    unsafe os_rt_say(t.data(), t.size())
}

var seen:     [u32; 64]
var work:     [u32; 8]
var finished: u32 = 0
var slept:    u32 = 0

fn note_core() {
    const id = unsafe threads_apic_id()
    if id < 64 {
        __builtin_atomic_fetch_add(&seen[id as usize], 1, MemoryOrder::Relaxed)
    }
}

fn spread(arg: unsafe *void) {
    const k = unsafe (arg as usize)
    for var r: u32 = 0; r < 40; ++r {
        note_core()

        for var j: u32 = 0; j < 5000; ++j {
            __builtin_atomic_fetch_add(&work[k], 1, MemoryOrder::Relaxed)
        }

        if r % 10 == 9 {
            const t0 = time::monotonic_ns()
            time::sleep_ns(2000000)
            if time::monotonic_ns() - t0 >= 2000000 {
                __builtin_atomic_fetch_add(&slept, 1, MemoryOrder::Relaxed)
            }
        }
    }

    // uncounted rounds until some thread woke on every core that came
    // online, or 2 s: a loaded host may run a core late, not never
    const want = unsafe os_thread_cores()
    const t0   = time::monotonic_ns()
    while cores_seen() < want && time::monotonic_ns() - t0 < 2000000000 {
        time::sleep_ns(2000000)
        note_core()
    }

    __builtin_atomic_fetch_add(&finished, 1, MemoryOrder::Release)
    sync::wake_one(const &finished)
}

fn deep(n: u32) -> u64 {
    var buf: [u8; 512]
    buf[(n * 7) % 512] = n as u8
    if n == 0 {
        return buf[0]
    }

    return deep(n - 1) + buf[(n * 7) % 512]
}

var mode:  u8  = 0
var calls: u32 = 0
var wrong: u32 = 0

fn bios(arg: unsafe *void) {
    var last = unsafe int1a::ticks()
    for var r: u32 = 0; r < 300; ++r {
        osthread::yield_now()
        note_core()

        const t = unsafe int1a::ticks()
        if t < last || unsafe int10::get_mode() != mode {
            __builtin_atomic_fetch_add(&wrong, 1, MemoryOrder::Relaxed)
        }

        last = t
        __builtin_atomic_fetch_add(&calls, 2, MemoryOrder::Relaxed)
    }
}

fn cores_seen() -> u32 {
    var cores: u32 = 0
    for var i: usize = 0; i < 64; ++i {
        if seen[i] != 0 {
            cores += 1
        }
    }

    return cores
}

var go:   u32 = 0
var ran:  u32 = 0

fn holder(arg: unsafe *void) {
    while __builtin_atomic_load(const &go, MemoryOrder::Acquire) == 0 {
        sync::wait(const &go, 0, null)
    }

    __builtin_atomic_fetch_add(&ran, 1, MemoryOrder::Relaxed)
}

var sink: u64 = 0

fn overflow(arg: unsafe *void) {
    sink = deep(8)
    osthread::yield_now()
}

fn run() {
    try {
        eval if defined!(SPREAD) {
            var ts: [osthread::Thread]
            for var k: usize = 0; k < 6; ++k {
                ts.push(
                    unsafe osthread::create(
                        spread,
                        unsafe (k as unsafe *void),
                        osthread::Options { stack_size: 1024 },
                    ),
                )
            }

            loop {
                const n = __builtin_atomic_load(const &finished, MemoryOrder::Acquire)
                if n == 6 {
                    break
                }

                sync::wait(const &finished, n, 1000000000)
            }

            while ts.size() > 0 {
                var t? = ts.pop()
                if t != null {
                    osthread::join(t)
                }
            }

            var sum: u64 = 0
            for var i: usize = 0; i < 8; ++i {
                sum += work[i]
            }

            say(f"t16 spread: cores {cores_seen()}, work {sum}, sleeps {slept}")
        }

        eval if defined!(BIOS) {
            mode = unsafe int10::get_mode()
            var ts: [osthread::Thread]
            for var k: usize = 0; k < 4; ++k {
                ts.push(unsafe osthread::create(bios, &null, osthread::Options {}))
            }

            while ts.size() > 0 {
                var t? = ts.pop()
                if t != null {
                    osthread::join(t)
                }
            }

            say(f"t16 bios: cores {cores_seen()}, calls {calls}, wrong {wrong}")
        }

        eval if defined!(MANY) {
            var ts: [osthread::Thread]
            for var k: u32 = 0; k < 32; ++k {
                try {
                    ts.push(unsafe osthread::create(holder, &null, osthread::Options { stack_size: 1024 }))
                } catch {
                    break
                }
            }

            const made = ts.size()
            __builtin_atomic_store(&go, 1, MemoryOrder::Release)
            sync::wake_all(const &go)
            while ts.size() > 0 {
                var t? = ts.pop()
                if t != null {
                    osthread::join(t)
                }
            }

            // no formatting: the image stays small, and so leaves memory
            // under 64 KiB past it
            var line: [u8; 32]
            const head = "t16 many: "
            var n: usize = 0
            for var i: usize = 0; i < head.size(); ++i {
                line[n] = head.data()[i]
                n += 1
            }

            if made >= 10 {
                line[n] = ('0' as u8) + (made / 10) as u8
                n += 1
            }

            line[n] = ('0' as u8) + (made % 10) as u8
            n += 1
            const tail = if ran as usize == made => " all ran\n" else => " lost\n"
            for var i: usize = 0; i < tail.size(); ++i {
                line[n] = tail.data()[i]
                n += 1
            }

            unsafe os_rt_say(&line[0], n)
        }

        eval if defined!(EXIT) {
            unsafe threads16_state_save()
            for var k: usize = 0; k < 4; ++k {
                osthread::join(unsafe osthread::create(spread, unsafe (k as unsafe *void), osthread::Options {}))
            }

            // what returning from main does
            unsafe os_thread_shutdown()
            const d = unsafe threads16_state_diff()
            // the BIOS's tick count moves again
            const t0 = unsafe int1a::ticks()
            var moved = false
            for var i: u32 = 0; i < 50000000 && !moved; ++i {
                moved = unsafe int1a::ticks() != t0
            }

            say(f"t16 exit: differs at {d}, ticks move {moved}")
        }

        eval if defined!(OVERFLOW) {
            var t = unsafe osthread::create(overflow, &null, osthread::Options { stack_size: 1024 })
            osthread::join(t)
            say("t16 overflow: not reached")
        }
    } catch {
        say("t16: create failed")
    }

    say("t16: done")
}

fn main() -> i32 {
    run()
    return 0
}
