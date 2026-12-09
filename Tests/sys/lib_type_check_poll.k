// sys::poll type-checks on each kind of target it has a backend for: io_uring and
// epoll (Linux), kqueue (FreeBSD, NetBSD, macOS), the completion port (Windows) and
// poll_oneoff (WASI). lib/use_poll.k calls what every target has, lib/use_poll_hosted.k
// the watch on a child's end, which WASI does not have: there the call does not compile.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell, sysroot-x86_64-linux-musl, sysroot-x86_64-linux-gnu, sysroot-aarch64-linux-musl
// REQUIRES: sysroot-x86_64-freebsd, sysroot-x86_64-netbsd, sysroot-x86_64-windows-gnu
// REQUIRES: sysroot-x86_64-windows-msvc, sysroot-arm64-macosx, sysroot-x86_64-macosx, sysroot-wasm32-wasi
// RUN: rm -rf %t.sys
// RUN: python3 %S/../../Scripts/sys_gen.py matrix | %FileCheck --check-prefix=MATRIX %s
// RUN: python3 %S/../../Scripts/sys_gen.py gen --out %t.sys
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-linux-musl %S/lib/use_poll.k %S/lib/use_poll_hosted.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-linux-gnu %S/lib/use_poll.k %S/lib/use_poll_hosted.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target aarch64-linux-musl %S/lib/use_poll.k %S/lib/use_poll_hosted.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-unknown-freebsd %S/lib/use_poll.k %S/lib/use_poll_hosted.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-unknown-netbsd %S/lib/use_poll.k %S/lib/use_poll_hosted.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-windows-gnu %S/lib/use_poll.k %S/lib/use_poll_hosted.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-windows-msvc %S/lib/use_poll.k %S/lib/use_poll_hosted.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target arm64-apple-macosx11.0 %S/lib/use_poll.k %S/lib/use_poll_hosted.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target x86_64-apple-macosx10.15 %S/lib/use_poll.k %S/lib/use_poll_hosted.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: %kairo --type-check-only --sys-dir %t.sys --target wasm32-wasi %S/lib/use_poll.k 2>&1 | %FileCheck --allow-empty --check-prefix=CLEAN %s
// RUN: { %kairo --type-check-only --sys-dir %t.sys --target wasm32-wasi %S/lib/use_poll_hosted.k || true; } 2>&1 | %FileCheck --check-prefix=NOWATCH %s
// MATRIX: poll::read_nonblocking
// MATRIX: poll::write_nonblocking
// CLEAN-NOT: error
// CLEAN-NOT: warning
// NOWATCH: error [SC396E]: 'watch_exit' is unavailable: the tier runs one program and cannot start another, so there is no child to watch
