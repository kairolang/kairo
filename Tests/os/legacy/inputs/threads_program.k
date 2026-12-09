// Shared by the thread run tests of Tests/os/legacy and Tests/os/uefi (no
// RUN line): sys::osthread, sys::sync and sys::time on the os layer's
// scheduler, under UEFI and on x86 with no OS. -D picks the case; each
// prints one line through the runtime's console and "threads: done", then
// a UEFI image powers the machine off and a BIOS one halts.
//   JOIN      two threads add to a counter; join both
//   PREEMPT   a thread spins on an atomic with no call in its loop until a
//             thread created after it sets it: only preemption lets it end
//   TLS       a `thread` global, written by each thread, per thread
//   MANY      32 threads, far more than any core count, add 10000 each
//   WAKE      two threads alternate 1000 times through one word; a timed
//             wait and a sleep return no earlier than asked
//   CANARY    a thread overruns its stack: the canary stops the program
//   HEAP      threads allocate and free from mimalloc at once, and free
//             blocks another thread allocated
//   SLEEPY    a thread sleeps 20 ms then sets a flag while main only
//             yields: the sleep ends though no thread ever blocks
//   VECTOR    two threads run long f64 loops across preemption and get the
//             results the main thread got alone; with -DXSAVE the program
//             turns XSAVE on first (inputs/threads_xsave.c)
//   RATE      the counter's rate is found (whatever times it on this
//             machine) and plausible, and a thread sleeps on it
//   X87       with inputs/threads_more.c: two threads count to 30 million
//             on the x87 register stack across preemption, each exactly
//   CRASH2    two threads crash, each with a long message, the second
//             while the first may still be writing: one report only
//   SMALL     strings pushed on a machine too small for a mimalloc arena,
//             then a thread, which needs 128 KiB and may not fit
//   FWSTACK   (UEFI) a thread with a 64 KiB stack prints from a few KiB
//             above its limit: the firmware call runs on the gate's stack
//   SUITE     with inputs/threads_more.c: wake_one wakes one waiter and
//             wake_all the rest; a wake of one word wakes no waiter of
//             another, bucket or not; a timed wait raced by wakes returns
//             once each time; sleeps of 30, 20 and 10 ms end in reverse
//             order and none early; a 64-aligned thread-local is aligned
//             in every thread; two threads with scoped allocators open at
//             once allocate from their own; a red-zone leaf keeps its
//             locals under preemption
//   JOINSELF  a thread joins itself: the hosted message, and the stop
//   DETACHED  main returns while detached threads still run: they stop
//   TTY       a thread with a 64 KiB stack writes through sys::tty with
//             about 52 KiB of it in use: under UEFI the console's firmware
//             calls run on the gate's stack
//   EBS       (UEFI) the first thread is created after ExitBootServices,
//             when the firmware's Stall is gone, and sleeps; with -DUART
//             and inputs/threads_uart.c the result goes to the virt UART

import builtin::base::alloc::*
import sys::error::*
import sys::osthread
import sys::sync
import sys::time

eval if defined!(TTY) {
    import sys::handle
    import sys::os_str as os_str
    import sys::tty
}

ffi "c" {
    fn os_rt_say(msg: *const u8, len: usize)
}

fn say(s: string) {
    var t = s + "\n"
    unsafe os_rt_say(t.data(), t.size())
}

var counter: u32 = 0
var flag:    u32 = 0
var turn:    u32 = 0
var slots:   [u64; 4]
thread mine: u64 = 7

fn add(arg: unsafe *void) {
    __builtin_atomic_fetch_add(&counter, unsafe (arg as usize) as u32, MemoryOrder::Relaxed)
}

fn spinner(arg: unsafe *void) {
    while __builtin_atomic_load(const &flag, MemoryOrder::Acquire) == 0 { }
    __builtin_atomic_store(&counter, 1, MemoryOrder::Release)
}

fn setter(arg: unsafe *void) {
    __builtin_atomic_store(&flag, 1, MemoryOrder::Release)
}

fn tls_worker(arg: unsafe *void) {
    const k = unsafe (arg as usize)
    mine = mine * 100 + (k as u64)
    for var i: u32 = 0; i < 1000; ++i {
        mine += 1
        if i % 100 == 0 { osthread::yield_now() }
    }

    slots[k] = mine
}

fn many(arg: unsafe *void) {
    for var i: u32 = 0; i < 10000; ++i {
        __builtin_atomic_fetch_add(&counter, 1, MemoryOrder::Relaxed)
        if i % 1000 == 0 { osthread::yield_now() }
    }
}

fn player(arg: unsafe *void) {
    const me = unsafe (arg as usize) as u32
    for var i: u32 = 0; i < 1000; ++i {
        while __builtin_atomic_load(const &turn, MemoryOrder::Acquire) != me {
            sync::wait(const &turn, 1 - me, null)
        }

        __builtin_atomic_fetch_add(&counter, 1, MemoryOrder::Relaxed)
        __builtin_atomic_store(&turn, 1 - me, MemoryOrder::Release)
        sync::wake_all(const &turn)
    }
}

fn deep(n: u32) -> u64 {
    var buf: [u8; 4096]
    buf[(n * 7) % 4096] = n as u8
    if n == 0 {
        osthread::yield_now()
        return buf[0] as u64
    }

    return deep(n - 1) + buf[(n * 7) % 4096] as u64
}

fn overflow(arg: unsafe *void) {
    slots[0] = deep(20)
}

fn heap_worker(arg: unsafe *void) {
    const k = unsafe (arg as usize)
    var total: u64 = 0
    for var r: u32 = 0; r < 50; ++r {
        var words: [string]
        for var i: u32 = 0; i < 200; ++i {
            words.push(f"thread {k} round {r} word {i}")
        }

        for w in words {
            total += w.size() as u64
        }

        osthread::yield_now()
    }

    slots[k] = total
}

var handed: [string]

eval if defined!(XSAVE) {
    ffi "c" {
        fn threads_enable_xsave() -> i32
    }
}

fn float_work(seed: u64) -> f64 {
    var x: f64 = 1.0
    var y: f64 = (seed as f64) * 0.5
    for var i: u32 = 0; i < 3000000; ++i {
        x = x * 1.0000001 + y
        y = y * 0.999999 + 0.25
    }

    return x + y
}

var floats: [f64; 3]

fn float_thread(arg: unsafe *void) {
    const k = unsafe (arg as usize)
    floats[k] = float_work(k as u64)
}

fn crasher(arg: unsafe *void) {
    const k = unsafe (arg as usize)
    var text = f"crash {k}:"
    for var i: u32 = 0; i < 300; ++i {
        text += f" {k}{i}"
    }

    crash!(text)
}

fn deep_say(n: u32) -> u64 {
    var buf: [u8; 4096]
    buf[(n * 7) % 4096] = n as u8
    if n == 0 {
        say("threads fwstack: printed from deep in a 64 KiB stack")
        return buf[0] as u64
    }

    return deep_say(n - 1) + buf[(n * 7) % 4096] as u64
}

fn fw_deep(arg: unsafe *void) {
    slots[0] = deep_say(13)
}

eval if defined!(SUITE) {
    ffi "c" {
        fn threads_tls64_addr() -> usize
        fn threads_redzone_leaf(n: i64) -> i64
    }

    fn tls64_thread(arg: unsafe *void) {
        const k = unsafe (arg as usize)
        addrs[k] = unsafe threads_tls64_addr()
        osthread::yield_now()
        if unsafe threads_tls64_addr() != addrs[k] {
            addrs[k] = 1
        }
    }

    fn redzone_thread(arg: unsafe *void) {
        const k = unsafe (arg as usize)
        bads[k] = unsafe threads_redzone_leaf(3000000)
    }
}

eval if defined!(RATE) {
    import sys::standin::clock as standin_clock
}

eval if defined!(UART) {
    ffi "c" {
        fn threads_uart_say(msg: *const u8, len: usize)
    }
}

eval if defined!(X87) {
    ffi "c" {
        fn threads_x87_count(n: i32) -> i64
    }

    fn x87_thread(arg: unsafe *void) {
        const k = unsafe (arg as usize)
        slots[k] = unsafe threads_x87_count(30000000) as u64
    }
}

var gate:    u32 = 0
var woke:    u32 = 0
var parked:  u32 = 0
var cells:   [u32; 64]
var tw:      u32 = 0
var results: u32 = 0
var order:   [u32; 4]
var norder:  u32 = 0
var early:   u32 = 0
var addrs:   [usize; 4]
var oks:     [u32; 4]
var bads:    [i64; 4]

fn waiter(arg: unsafe *void) {
    __builtin_atomic_fetch_add(&parked, 1, MemoryOrder::Relaxed)
    sync::wait(const &gate, 0, null)
    __builtin_atomic_fetch_add(&woke, 1, MemoryOrder::Relaxed)
}

fn cell_waiter(arg: unsafe *void) {
    const k = unsafe (arg as usize)
    __builtin_atomic_fetch_add(&parked, 1, MemoryOrder::Relaxed)
    sync::wait(const &cells[k], 0, null)
    __builtin_atomic_fetch_add(&woke, 1, MemoryOrder::Relaxed)
}

fn timed_waiter(arg: unsafe *void) {
    for var i: u32 = 0; i < 200; ++i {
        sync::wait(const &tw, 0, 1000000)
        __builtin_atomic_fetch_add(&results, 1, MemoryOrder::Relaxed)
    }
}

fn sleep_for(arg: unsafe *void) {
    const k  = unsafe (arg as usize) as u32
    const ns = ((40 - 10 * k) as u64) * 1000000
    const t0 = time::monotonic_ns()
    time::sleep_ns(ns)
    if time::monotonic_ns() - t0 < ns {
        __builtin_atomic_fetch_add(&early, 1, MemoryOrder::Relaxed)
    }

    const at = __builtin_atomic_fetch_add(&norder, 1, MemoryOrder::Relaxed)
    order[at] = k
}

// Two scoped allocators, each a bump arena of its own, as
// Tests/alloc/scoped_block.k has them.
static arena:  [u8; 131072]
static cursor: [usize; 2]

eval ARENA: usize = 65536

fn arena_base(k: usize) -> unsafe *u8 { unsafe { return (&arena[0] as unsafe *u8) + k * ARENA } }
fn in_arena(k: usize, p: unsafe *const u8) -> bool {
    const a  = p as usize
    const lo = arena_base(k) as usize
    return a >= lo && a < lo + ARENA
}
fn arena_alloc(k: usize, size: usize, align: usize) -> unsafe *u8 {
    const at = align_up(cursor[k], align)
    if at + size > ARENA { crash!("arena full") }
    cursor[k] = at + size
    return arena_base(k) + at
}
fn arena_realloc(k: usize, ptr: unsafe *u8, o: usize, n: usize, align: usize) -> unsafe *u8 {
    var unsafe *q = arena_alloc(k, n, align)
    __builtin_copy(q, ptr, if o < n => o else => n)
    return q
}

class ArenaA {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 { return arena_alloc(0, size, align) }
    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) { }
    pub static fn resize(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> bool { return false }
    pub static fn realloc(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> unsafe *u8 { return arena_realloc(0, ptr, o, n, align) }
    pub static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 { return arena_alloc(0, size, align) }
    pub static fn enter() -> usize { return cursor[0] }
    pub static fn leave(m: usize) { cursor[0] = m }
    pub static fn range() -> (unsafe *u8, unsafe *u8) { return (arena_base(0), arena_base(0) + ARENA) }
}

class ArenaB {
    pub static fn alloc(size: usize, align: usize) -> unsafe *u8 { return arena_alloc(1, size, align) }
    pub static fn free(ptr: unsafe *u8, size: usize, align: usize) { }
    pub static fn resize(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> bool { return false }
    pub static fn realloc(ptr: unsafe *u8, o: usize, n: usize, align: usize) -> unsafe *u8 { return arena_realloc(1, ptr, o, n, align) }
    pub static fn alloc_zeroed(size: usize, align: usize) -> unsafe *u8 { return arena_alloc(1, size, align) }
    pub static fn enter() -> usize { return cursor[1] }
    pub static fn leave(m: usize) { cursor[1] = m }
    pub static fn range() -> (unsafe *u8, unsafe *u8) { return (arena_base(1), arena_base(1) + ARENA) }
}

class Node {
    pub var v: i64
    fn Node(self, v: i64) { self.v = v }
}

fn node_addr(n: *Node) -> unsafe *const u8 { return unsafe (n as unsafe *const u8) }

fn scoped_thread(arg: unsafe *void) {
    const k = unsafe (arg as usize)
    var ok = true
    if k == 0 {
        @set_scoped_allocator(ArenaA) {
            var *a = @create Node(1i64)
            osthread::yield_now()
            var *b = @create Node(2i64)
            ok = in_arena(0, node_addr(a)) && in_arena(0, node_addr(b))
            @destroy a
            @destroy b
        }
    } else {
        @set_scoped_allocator(ArenaB) {
            var *a = @create Node(3i64)
            osthread::yield_now()
            var *b = @create Node(4i64)
            ok = in_arena(1, node_addr(a)) && in_arena(1, node_addr(b))
            @destroy a
            @destroy b
        }
    }

    var *after = @create Node(5i64)
    if in_arena(0, node_addr(after)) || in_arena(1, node_addr(after)) {
        ok = false
    }

    @destroy after
    oks[k] = if ok => 1 else => 0
}

var self_handle: [osthread::Thread]

fn self_joiner(arg: unsafe *void) {
    while __builtin_atomic_load(const &flag, MemoryOrder::Acquire) == 0 {
        osthread::yield_now()
    }

    var t? = self_handle.pop()
    if t != null {
        osthread::join(t)
    }
}

// Spins until main says it returns, then reports if it still runs 100 ms
// later: by then the program should have stopped every thread.
fn forever(arg: unsafe *void) {
    while __builtin_atomic_load(const &flag, MemoryOrder::Acquire) == 0 { osthread::yield_now() }
    const t0 = time::monotonic_ns()
    loop {
        if time::monotonic_ns() - t0 > 100000000 {
            say("threads detached: a thread ran after main returned")
            return
        }

        osthread::yield_now()
    }
}

eval TTY_DEPTH: u32 = 40

eval if defined!(TTY) {
    fn deep_tty(n: u32) -> u64 {
        var buf: [u8; 1024]
        buf[(n * 7) % 1024] = n as u8
        if n == 0 {
            try {
                tty::write_text(handle::stdout(), os_str::OsStr::of("threads tty: written from deep in a 64 KiB stack\n").bytes())
            } catch {
                say("threads tty: the write failed")
            }

            return buf[0] as u64
        }

        return deep_tty(n - 1) + buf[(n * 7) % 1024] as u64
    }

    fn tty_deep(arg: unsafe *void) {
        slots[0] = deep_tty(TTY_DEPTH)
    }
}

fn sleeper(arg: unsafe *void) {
    time::sleep_ns(20000000)
    __builtin_atomic_store(&flag, 1, MemoryOrder::Release)
}

fn freer(arg: unsafe *void) {
    handed.clear()
    handed.shrink_to_fit()
}

fn run() panic(SpawnError!) {
    eval if defined!(JOIN) {
        const main_id = osthread::current_id()
        var a = unsafe osthread::create(add, unsafe (40 as usize as unsafe *void), osthread::Options {})
        var b = unsafe osthread::create(add, unsafe (2 as usize as unsafe *void), osthread::Options { stack_size: 1 })
        osthread::join(a)
        osthread::join(b)
        say(f"threads join: sum {__builtin_atomic_load(const &counter, MemoryOrder::Relaxed)}, main id {main_id}")
    }

    eval if defined!(PREEMPT) {
        var s = unsafe osthread::create(spinner, &null, osthread::Options {})
        var t = unsafe osthread::create(setter, &null, osthread::Options {})
        osthread::join(s)
        osthread::join(t)
        say(f"threads preempt: the spinner ended, counter {__builtin_atomic_load(const &counter, MemoryOrder::Acquire)}")
    }

    eval if defined!(TLS) {
        mine = 1
        var a = unsafe osthread::create(tls_worker, unsafe (1 as usize as unsafe *void), osthread::Options {})
        var b = unsafe osthread::create(tls_worker, unsafe (2 as usize as unsafe *void), osthread::Options {})
        var c = unsafe osthread::create(tls_worker, unsafe (3 as usize as unsafe *void), osthread::Options {})
        osthread::join(a)
        osthread::join(b)
        osthread::join(c)
        say(f"threads tls: {slots[1]} {slots[2]} {slots[3]}, main {mine}")
    }

    eval if defined!(MANY) {
        var all: [osthread::Thread]
        for var i: u32 = 0; i < 32; ++i {
            all.push(unsafe osthread::create(many, &null, osthread::Options {}))
        }

        while all.size() > 0 {
            var t? = all.pop()
            if t != null {
                osthread::join(t)
            }
        }

        say(f"threads many: {__builtin_atomic_load(const &counter, MemoryOrder::Relaxed)}")
    }

    eval if defined!(WAKE) {
        var a = unsafe osthread::create(player, unsafe (0 as usize as unsafe *void), osthread::Options {})
        var b = unsafe osthread::create(player, unsafe (1 as usize as unsafe *void), osthread::Options {})
        osthread::join(a)
        osthread::join(b)
        const t0 = time::monotonic_ns()
        const woke = sync::wait(const &flag, 0, 5000000)
        const t1 = time::monotonic_ns()
        time::sleep_ns(10000000)
        const t2 = time::monotonic_ns()
        say(f"threads wake: {__builtin_atomic_load(const &counter, MemoryOrder::Relaxed)} turns, timed wait {woke} after 5 ms {t1 - t0 >= 5000000}, sleep 10 ms {t2 - t1 >= 10000000}")
    }

    eval if defined!(CANARY) {
        var t = unsafe osthread::create(overflow, &null, osthread::Options { stack_size: 65536 })
        osthread::join(t)
        say("threads canary: not reached")
    }

    eval if defined!(SLEEPY) {
        var s = unsafe osthread::create(sleeper, &null, osthread::Options {})
        var spins: u64 = 0
        while __builtin_atomic_load(const &flag, MemoryOrder::Acquire) == 0 {
            osthread::yield_now()
            spins += 1
        }

        osthread::join(s)
        say(f"threads sleepy: the sleeper woke while main yielded {spins > 0}")
    }

    eval if defined!(VECTOR) {
        var xsave = 0
        eval if defined!(XSAVE) {
            xsave = unsafe threads_enable_xsave()
        }

        const want1 = float_work(1)
        const want2 = float_work(2)
        var a = unsafe osthread::create(float_thread, unsafe (1 as usize as unsafe *void), osthread::Options {})
        var b = unsafe osthread::create(float_thread, unsafe (2 as usize as unsafe *void), osthread::Options {})
        osthread::join(a)
        osthread::join(b)
        say(f"threads vector: xsave {xsave}, same results {floats[1] == want1 && floats[2] == want2}")
    }

    eval if defined!(RATE) {
        const hz = standin_clock::counter_rate()
        var s = unsafe osthread::create(sleeper, &null, osthread::Options {})
        osthread::join(s)
        say(f"threads rate: plausible {hz >= 100000000 && hz <= 20000000000}, slept, flag {flag}")
    }

    eval if defined!(X87) {
        var a = unsafe osthread::create(x87_thread, unsafe (1 as usize as unsafe *void), osthread::Options {})
        var b = unsafe osthread::create(x87_thread, unsafe (2 as usize as unsafe *void), osthread::Options {})
        osthread::join(a)
        osthread::join(b)
        say(f"threads x87: {slots[1]} {slots[2]}")
    }

    eval if defined!(CRASH2) {
        var a = unsafe osthread::create(crasher, unsafe (1 as usize as unsafe *void), osthread::Options {})
        var b = unsafe osthread::create(crasher, unsafe (2 as usize as unsafe *void), osthread::Options {})
        osthread::join(a)
        osthread::join(b)
        say("threads crash2: not reached")
    }

    eval if defined!(SMALL) {
        var words: [string]
        var total: usize = 0
        for var i: u32 = 0; i < 200; ++i {
            words.push(f"word number {i}")
        }

        for w in words {
            total += w.size()
        }

        say(f"threads small: {words.size()} words, {total} bytes")
        var t = unsafe osthread::create(add, unsafe (1 as usize as unsafe *void), osthread::Options {})
        osthread::join(t)
        say(f"threads small: a thread ran, counter {counter}")
    }

    eval if defined!(FWSTACK) {
        var t = unsafe osthread::create(fw_deep, &null, osthread::Options { stack_size: 65536 })
        osthread::join(t)
        say("threads fwstack: joined")
    }

    eval if defined!(SUITE) {
        var ws: [osthread::Thread]
        for var i: u32 = 0; i < 3; ++i {
            ws.push(unsafe osthread::create(waiter, &null, osthread::Options {}))
        }

        while __builtin_atomic_load(const &parked, MemoryOrder::Relaxed) < 3 { osthread::yield_now() }
        for var i: u32 = 0; i < 20; ++i { osthread::yield_now() }
        sync::wake_one(const &gate)
        for var i: u32 = 0; i < 20; ++i { osthread::yield_now() }
        const one = __builtin_atomic_load(const &woke, MemoryOrder::Relaxed)
        sync::wake_all(const &gate)
        while ws.size() > 0 {
            var t? = ws.pop()
            if t != null { osthread::join(t) }
        }

        say(f"suite wake: wake_one woke {one}, wake_all the rest, {woke} in all")

        __builtin_atomic_store(&woke, 0, MemoryOrder::Relaxed)
        __builtin_atomic_store(&parked, 0, MemoryOrder::Relaxed)
        for var k: usize = 1; k <= 16; ++k {
            ws.push(unsafe osthread::create(cell_waiter, unsafe (k as unsafe *void), osthread::Options {}))
        }

        while __builtin_atomic_load(const &parked, MemoryOrder::Relaxed) < 16 { osthread::yield_now() }
        for var i: u32 = 0; i < 20; ++i { osthread::yield_now() }
        sync::wake_all(const &cells[0])
        for var i: u32 = 0; i < 20; ++i { osthread::yield_now() }
        const stray = __builtin_atomic_load(const &woke, MemoryOrder::Relaxed)
        for var k: usize = 1; k <= 16; ++k { sync::wake_all(const &cells[k]) }
        while ws.size() > 0 {
            var t? = ws.pop()
            if t != null { osthread::join(t) }
        }

        say(f"suite buckets: a wake of another word woke {stray}, its own {woke}")

        var tt = unsafe osthread::create(timed_waiter, &null, osthread::Options {})
        for var i: u32 = 0; i < 400; ++i {
            sync::wake_one(const &tw)
            osthread::yield_now()
        }

        osthread::join(tt)
        say(f"suite timeout race: {results} waits returned")

        for var k: usize = 1; k <= 3; ++k {
            ws.push(unsafe osthread::create(sleep_for, unsafe (k as unsafe *void), osthread::Options {}))
        }

        while ws.size() > 0 {
            var t? = ws.pop()
            if t != null { osthread::join(t) }
        }

        say(f"suite sleep order: {order[0]} {order[1]} {order[2]}, early {early}")

        addrs[0] = unsafe threads_tls64_addr()
        var a = unsafe osthread::create(tls64_thread, unsafe (1 as usize as unsafe *void), osthread::Options {})
        var b = unsafe osthread::create(tls64_thread, unsafe (2 as usize as unsafe *void), osthread::Options {})
        osthread::join(a)
        osthread::join(b)
        const aligned = addrs[0] % 64 == 0 && addrs[1] % 64 == 0 && addrs[2] % 64 == 0
        const distinct = addrs[0] != addrs[1] && addrs[1] != addrs[2] && addrs[0] != addrs[2]
        say(f"suite tls64: aligned {aligned}, distinct {distinct}")

        var sa = unsafe osthread::create(scoped_thread, unsafe (0 as usize as unsafe *void), osthread::Options {})
        var sb = unsafe osthread::create(scoped_thread, unsafe (1 as usize as unsafe *void), osthread::Options {})
        osthread::join(sa)
        osthread::join(sb)
        say(f"suite scoped: each thread's scope its own {oks[0] == 1 && oks[1] == 1}")

        var ra = unsafe osthread::create(redzone_thread, unsafe (1 as usize as unsafe *void), osthread::Options {})
        var rb = unsafe osthread::create(redzone_thread, unsafe (2 as usize as unsafe *void), osthread::Options {})
        osthread::join(ra)
        osthread::join(rb)
        say(f"suite red zone: bad reads {bads[1] + bads[2]}")
    }

    eval if defined!(JOINSELF) {
        self_handle.push(unsafe osthread::create(self_joiner, &null, osthread::Options {}))
        __builtin_atomic_store(&flag, 1, MemoryOrder::Release)
        for var i: u32 = 0; i < 100; ++i { osthread::yield_now() }
        say("threads joinself: not reached")
    }

    eval if defined!(DETACHED) {
        for var i: u32 = 0; i < 3; ++i {
            var t = unsafe osthread::create(forever, &null, osthread::Options {})
            osthread::detach(t)
        }

        osthread::yield_now()
        __builtin_atomic_store(&flag, 1, MemoryOrder::Release)
        say("threads detached: main returns")
    }

    eval if defined!(TTY) {
        var t = unsafe osthread::create(tty_deep, &null, osthread::Options { stack_size: 65536 })
        osthread::join(t)
        say("threads tty: joined")
    }

    eval if defined!(EBS) {
        eval if defined!(__UEFI__) {
            if uefi_image::exit_boot_services() != 0 {
                say("threads ebs: exit_boot_services failed")
                return
            }

            const t0 = time::monotonic_ns()
            var s = unsafe osthread::create(sleeper, &null, osthread::Options {})
            osthread::join(s)
            const slept = time::monotonic_ns() - t0 >= 20000000
            eval if defined!(UART) {
                const line = f"threads ebs: slept 20 ms {slept}, flag {flag}\n"
                unsafe threads_uart_say(line.data(), line.size())
            } else {
                say(f"threads ebs: slept 20 ms {slept}, flag {flag}")
            }
        }
    }

    eval if defined!(HEAP) {
        for var i: u32 = 0; i < 2000; ++i {
            handed.push(f"handed {i}")
        }

        var f = unsafe osthread::create(freer, &null, osthread::Options {})
        var a = unsafe osthread::create(heap_worker, unsafe (1 as usize as unsafe *void), osthread::Options {})
        var b = unsafe osthread::create(heap_worker, unsafe (2 as usize as unsafe *void), osthread::Options {})
        var c = unsafe osthread::create(heap_worker, unsafe (3 as usize as unsafe *void), osthread::Options {})
        osthread::join(f)
        osthread::join(a)
        osthread::join(b)
        osthread::join(c)
        say(f"threads heap: {slots[1]} {slots[2]} {slots[3]}, handed back {handed.size()}")
    }
}

fn report() {
    try {
        run()
    } catch e: OutOfMemory {
        say("threads: create failed: out of memory")
    } catch {
        say("threads: create failed")
    }

    say("threads: done")
}

eval if defined!(__UEFI__) {
    import os::uefi::image as uefi_image
    import os::uefi::misc as efi_misc
    import os::uefi::uefibasetype as efi_base
    import os::uefi::uefispec as efi_spec

    ffi "c" fn efi_main(image: efi_base::EFI_HANDLE, st: unsafe *efi_spec::EFI_SYSTEM_TABLE) -> efi_base::EFI_STATUS {
        report()
        unsafe st->RuntimeServices->ResetSystem(efi_misc::EfiResetShutdown, efi_base::EFI_SUCCESS, 0, &null)
        return efi_base::EFI_SUCCESS
    }
} else {
    fn main() -> i32 {
        report()
        return 0
    }
}
