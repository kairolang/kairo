// SO_RCVTIMEO, SO_SNDTIMEO and SO_TIMESTAMP* through os::linux with a
// KernelSockTimeval: the original options on a 64-bit arch, the _NEW ones
// (64-bit time) on a 32-bit arch. On every arch a blocking read of an empty
// socket gives up with EAGAIN after the 200 ms set: a wrong option or layout
// sets no timeout, and the run's `timeout` fails the hang. A run given an
// argument is on the host kernel: it also reads both timeouts back at 16
// bytes and turns the timestamp options on. qemu-user returns length 0 and
// no value for the timeout getsockopt, and ENOPROTOOPT for SO_TIMESTAMPNS,
// SO_TIMESTAMPING and a 32-bit arch's SO_TIMESTAMP (SO_TIMESTAMP_NEW).

eval if defined!(__linux__) {
    import os::linux::misc as linux_misc
    import os::linux::socket as linux_socket
    import os::linux::sys as linux_sys
    import os::linux::types as linux_types
}
eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    import os::posix::errno as posix_errno
    import os::posix::misc as posix_misc
    import os::posix::socket as posix_socket
}
fn set_timeout(fd: i32, name: i32, sec: i64, usec: i64) unsafe -> bool {
    var tv: linux_types::KernelSockTimeval
    tv.tv_sec  = sec
    tv.tv_usec = usec
    return linux_sys::setsockopt(fd, posix_socket::SOL_SOCKET, name, &tv as unsafe *const void, 16) == 0
}

fn reads_back(fd: i32, name: i32, sec: i64, usec: i64) unsafe -> bool {
    var got: linux_types::KernelSockTimeval
    var len: u32                  = 16
    if linux_sys::getsockopt(
        fd,
        posix_socket::SOL_SOCKET,
        name,
        &got as unsafe *void,
        &len as unsafe *u32,
    ) != 0 {
        return false
    }

    return len == 16 && got.tv_sec == sec && got.tv_usec == usec
}

fn flag_on(fd: i32, name: i32) unsafe -> bool {
    var one: i32 = 1
    if linux_sys::setsockopt(fd, posix_socket::SOL_SOCKET, name, &one as unsafe *const void, 4) != 0 {
        return false
    }

    var v:   i32 = 0
    var len: u32 = 4
    if linux_sys::getsockopt(
        fd,
        posix_socket::SOL_SOCKET,
        name,
        &v as unsafe *void,
        &len as unsafe *u32,
    ) != 0 {
        return false
    }

    return len == 4 && v != 0
}

fn now_ns() unsafe -> i64 {
    var ts: linux_types::KernelTimespec
    if linux_sys::clock_gettime(posix_misc::CLOCK_MONOTONIC, &ts as unsafe *linux_types::KernelTimespec) != 0 {
        return -1
    }

    return ts.tv_sec * 1000000000 + ts.tv_nsec
}

fn main(argc: i32) -> i32 {
    unsafe {
        var sv: [i32; 2]
        if linux_sys::socketpair(
            posix_socket::AF_UNIX,
            posix_misc::SOCK_STREAM | linux_misc::SOCK_CLOEXEC,
            0,
            &sv[0] as unsafe *i32,
        ) != 0 {
            return 1
        }

        if !set_timeout(sv[0], linux_socket::SO_RCVTIMEO, 0, 200000) {
            return 2
        }

        if !set_timeout(sv[0], linux_socket::SO_SNDTIMEO, 3, 500000) {
            return 3
        }

        var buf: [u8; 1]
        var t0           = now_ns()
        if linux_sys::read(sv[0], &buf[0] as unsafe *void, 1) != -(posix_errno::EAGAIN as isize) {
            return 4
        }

        var waited = now_ns() - t0
        if t0 < 0 || waited < 150000000 || waited > 5000000000 {
            return 5
        }

        if argc > 1 {
            if !flag_on(sv[0], linux_socket::SO_TIMESTAMP) {
                return 6
            }

            if !flag_on(sv[0], linux_socket::SO_TIMESTAMPNS) {
                return 7
            }

            var zero: i32 = 0
            if linux_sys::setsockopt(
                sv[0],
                posix_socket::SOL_SOCKET,
                linux_socket::SO_TIMESTAMPING,
                &zero as unsafe *const void,
                4,
            ) != 0 {
                return 8
            }

            if !reads_back(sv[0], linux_socket::SO_RCVTIMEO, 0, 200000) {
                return 9
            }

            if !reads_back(sv[0], linux_socket::SO_SNDTIMEO, 3, 500000) {
                return 10
            }
        }

        linux_sys::close(sv[0])
        linux_sys::close(sv[1])
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: host-linux
// RUN: rm -rf %t && mkdir -p %t
// RUN: %kairo %s -o %t/host
// RUN: timeout 30 %t/host readback
// RUN: %if sysroot-i686-linux-musl %{ %kairo %s --target=i686-linux-musl -o %t/i686-linux-musl %}
// RUN: %if sysroot-i686-linux-musl && run-i686-linux-musl && host-x86_64 %{ timeout 30 %t/i686-linux-musl readback %}
// RUN: %if sysroot-i686-linux-musl && run-i686-linux-musl && !host-x86_64 %{ timeout 30 %t/i686-linux-musl %}
// RUN: %if sysroot-i686-linux-gnu %{ %kairo %s --target=i686-linux-gnu -o %t/i686-linux-gnu %}
// RUN: %if sysroot-i686-linux-gnu && run-i686-linux-gnu && host-x86_64 %{ timeout 30 %t/i686-linux-gnu readback %}
// RUN: %if sysroot-i686-linux-gnu && run-i686-linux-gnu && !host-x86_64 %{ timeout 30 %t/i686-linux-gnu %}
// RUN: %if sysroot-x86_64-linux-gnu %{ %kairo %s --target=x86_64-linux-gnu -o %t/x86_64-linux-gnu %}
// RUN: %if sysroot-x86_64-linux-gnu && run-x86_64-linux-gnu && host-x86_64 %{ timeout 30 %t/x86_64-linux-gnu readback %}
// RUN: %if sysroot-x86_64-linux-gnu && run-x86_64-linux-gnu && !host-x86_64 %{ timeout 30 %t/x86_64-linux-gnu %}
// RUN: %if sysroot-aarch64-linux-musl %{ %kairo %s --target=aarch64-linux-musl -o %t/aarch64-linux-musl %}
// RUN: %if sysroot-aarch64-linux-musl && run-aarch64-linux-musl %{ timeout 60 %t/aarch64-linux-musl %}
// RUN: %if sysroot-aarch64_be-linux-musl %{ %kairo %s --target=aarch64_be-linux-musl -o %t/aarch64_be-linux-musl %}
// RUN: %if sysroot-aarch64_be-linux-musl && run-aarch64_be-linux-musl %{ timeout 60 %t/aarch64_be-linux-musl %}
// RUN: %if sysroot-armv6-linux-musl %{ %kairo %s --target=armv6-linux-musl -o %t/armv6-linux-musl %}
// RUN: %if sysroot-armv6-linux-musl && run-armv6-linux-musl %{ timeout 60 %t/armv6-linux-musl %}
// RUN: %if sysroot-armv7-linux-musl %{ %kairo %s --target=armv7-linux-musl -o %t/armv7-linux-musl %}
// RUN: %if sysroot-armv7-linux-musl && run-armv7-linux-musl %{ timeout 60 %t/armv7-linux-musl %}
// RUN: %if sysroot-thumbv7-linux-musl %{ %kairo %s --target=thumbv7-linux-musl -o %t/thumbv7-linux-musl %}
// RUN: %if sysroot-thumbv7-linux-musl && run-thumbv7-linux-musl %{ timeout 60 %t/thumbv7-linux-musl %}
// RUN: %if sysroot-riscv32-linux-musl %{ %kairo %s --target=riscv32-linux-musl -o %t/riscv32-linux-musl %}
// RUN: %if sysroot-riscv32-linux-musl && run-riscv32-linux-musl %{ timeout 60 %t/riscv32-linux-musl %}
// RUN: %if sysroot-riscv64-linux-musl %{ %kairo %s --target=riscv64-linux-musl -o %t/riscv64-linux-musl %}
// RUN: %if sysroot-riscv64-linux-musl && run-riscv64-linux-musl %{ timeout 60 %t/riscv64-linux-musl %}
// RUN: %if sysroot-loongarch64-linux-musl %{ %kairo %s --target=loongarch64-linux-musl -o %t/loongarch64-linux-musl %}
// RUN: %if sysroot-loongarch64-linux-musl && run-loongarch64-linux-musl %{ timeout 60 %t/loongarch64-linux-musl %}
// RUN: %if sysroot-powerpc-linux-musl %{ %kairo %s --target=powerpc-linux-musl -o %t/powerpc-linux-musl %}
// RUN: %if sysroot-powerpc-linux-musl && run-powerpc-linux-musl %{ timeout 60 %t/powerpc-linux-musl %}
// RUN: %if sysroot-powerpc64-linux-musl %{ %kairo %s --target=powerpc64-linux-musl -o %t/powerpc64-linux-musl %}
// RUN: %if sysroot-powerpc64-linux-musl && run-powerpc64-linux-musl %{ timeout 60 %t/powerpc64-linux-musl %}
// RUN: %if sysroot-powerpc64le-linux-musl %{ %kairo %s --target=powerpc64le-linux-musl -o %t/powerpc64le-linux-musl %}
// RUN: %if sysroot-powerpc64le-linux-musl && run-powerpc64le-linux-musl %{ timeout 60 %t/powerpc64le-linux-musl %}
// RUN: %if sysroot-s390x-linux-musl %{ %kairo %s --target=s390x-linux-musl -o %t/s390x-linux-musl %}
// RUN: %if sysroot-s390x-linux-musl && run-s390x-linux-musl %{ timeout 60 %t/s390x-linux-musl %}
// RUN: %if sysroot-mips-linux-musl %{ %kairo %s --target=mips-linux-musl -o %t/mips-linux-musl %}
// RUN: %if sysroot-mips-linux-musl && run-mips-linux-musl %{ timeout 60 %t/mips-linux-musl %}
// RUN: %if sysroot-mipsel-linux-musl %{ %kairo %s --target=mipsel-linux-musl -o %t/mipsel-linux-musl %}
// RUN: %if sysroot-mipsel-linux-musl && run-mipsel-linux-musl %{ timeout 60 %t/mipsel-linux-musl %}
// RUN: %if sysroot-mips64-linux-musl %{ %kairo %s --target=mips64-linux-musl -o %t/mips64-linux-musl %}
// RUN: %if sysroot-mips64-linux-musl && run-mips64-linux-musl %{ timeout 60 %t/mips64-linux-musl %}
// RUN: %if sysroot-mips64el-linux-musl %{ %kairo %s --target=mips64el-linux-musl -o %t/mips64el-linux-musl %}
// RUN: %if sysroot-mips64el-linux-musl && run-mips64el-linux-musl %{ timeout 60 %t/mips64el-linux-musl %}
