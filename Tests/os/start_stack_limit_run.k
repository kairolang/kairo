// The main thread has the toolchain's fixed stack, 8 MiB, when the system
// started it with a smaller soft limit and a hard limit that allows more: the
// start-up code raises RLIMIT_STACK before main, and the kernel grows the
// running stack against the new limit. The program recurses through about
// 6 MiB of frames under a 1 MiB soft limit.

// Each frame holds a 4 KiB buffer that is written before the call and read
// after it, so the recursion cannot become a loop or a tail call.
fn deep(n: u32, buf: *u8) -> u32 {
    var frame: [u8; 4096]
    frame[(n % 4096) as usize] = n as u8
    *buf                       = frame[(n % 4096) as usize]
    if n == 0 {
        return 0
    }

    const r = deep(n - 1, buf)
    return r + frame[(n % 4096) as usize] as u32 + 1
}

fn main() -> i32 {
    var b: u8 = 0
    if deep(1500, &b) == 0 {
        return 1
    }

    return 0
}

// --- lit wiring ---
// REQUIRES: shell, host-linux
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: sh -c 'ulimit -S -s 1024 && %t.exe'
