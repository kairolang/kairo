// Shared by the proof_<arch>.k tests (no RUN line: lit.local.cfg excludes it).
// The 64-bit offset paths of os::linux: on a 32-bit arch each of
// these splits an offset above 4 GiB into a register pair (padded to an even
// slot on arm EABI, mips o32 and ppc32), mmap2 takes it in 4096-byte units
// and lseek goes through _llseek. A wrong split lands on another offset,
// which the reads below see.
eval if defined!(__linux__) {
    import os::linux::sys as linux_sys
}
eval if defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    import os::posix::errno as posix_errno
    import os::posix::fcntl as posix_fcntl
    import os::posix::misc as posix_misc
    import os::posix::types as posix_types
}
import std::ctypes::c_char
fn say(s: string) {
    unsafe linux_sys::write(1, unsafe (s.data() as unsafe *const u8), s.size())
}

fn main() -> i32 {
    // /tmp/os-pair-<pid>
    var path:  [u8; 48]
    var prefix          = "/tmp/os-pair-"
    var n:     usize    = 0
    while n < prefix.size() {
        path[n] = prefix.data()[n]
        n += 1
    }

    var pid              = unsafe linux_sys::getpid()
    var digits: [u8; 20]
    var nd:     usize    = 0
    while pid > 0 {
        digits[nd] = (48 + pid % 10) as u8
        pid        = pid / 10
        nd += 1
    }

    while nd > 0 {
        nd -= 1
        path[n] = digits[nd]
        n += 1
    }

    path[n] = 0
    var unsafe *cpath = unsafe (&path[0] as unsafe *const u8 as unsafe *const c_char)

    var fd = unsafe linux_sys::openat(
        posix_fcntl::AT_FDCWD,
        cpath,
        posix_fcntl::O_RDWR | posix_fcntl::O_CREAT | posix_fcntl::O_EXCL | posix_fcntl::O_CLOEXEC,
        384,
    )

    if fd < 0 {
        return 10
    }

    var f       = fd as i32
    var rc: i32 = 0

    // 5 GiB + 3 * 64 KiB: a multiple of every page size here (4, 16, 64 KiB)
    var base: i64          = 5368709120 + 196608
    var off:  i64          = base + 12345
    var msg                = "pairtest"
    var buf:  [u8; 8]
    var iov:  posix_types::IoVec
    var m:    isize        = 0
    if unsafe linux_sys::pwrite64(
        f,
        unsafe (msg.data() as unsafe *const u8 as unsafe *const void),
        8,
        off,
    ) != 8 {
        rc = 11
    } else if unsafe linux_sys::pread64(f, unsafe (&buf[0] as unsafe *void), 8, off) != 8 {
        rc = 12
    } else if buf[0] != 112 || buf[7] != 116 {
        rc = 13
    } else if unsafe linux_sys::pread64(f, unsafe (&buf[0] as unsafe *void), 2, off - 1) != 2 {
        rc = 14
    } else if buf[0] != 0 || buf[1] != 112 {
        rc = 15
    } else if unsafe linux_sys::lseek(f, 0, posix_misc::SEEK_END) != off + 8 {
        rc = 16
    } else if unsafe linux_sys::lseek(f, off, posix_misc::SEEK_SET) != off {
        rc = 17
    } else if unsafe linux_sys::ftruncate(f, off + 4) != 0 {
        rc = 18
    } else if unsafe linux_sys::lseek(f, 0, posix_misc::SEEK_END) != off + 4 {
        rc = 19
    } else if unsafe linux_sys::fallocate(f, 0, base + 1048576, 4096) != 0 {
        rc = 20
    } else if unsafe linux_sys::lseek(f, 0, posix_misc::SEEK_END) != base + 1048576 + 4096 {
        rc = 21
    } else {
        m = unsafe linux_sys::mmap(
            unsafe (&null as unsafe *void),
            65536,
            posix_misc::PROT_READ,
            posix_misc::MAP_SHARED,
            f,
            base,
        )

        if m < 0 && m > -4096 {
            rc = 22
        } else {
            var unsafe *page = unsafe (m as usize as unsafe *const u8)
            if unsafe page[12345] != 112 || unsafe page[12348] != 114 {
                rc = 23
            }

            unsafe linux_sys::munmap(unsafe (m as usize as unsafe *void), 65536)
        }
    }

    if rc == 0 {
        buf[0]       = 0
        iov.iov_base = unsafe (&buf[0] as unsafe *void)
        iov.iov_len  = 4
        var v = unsafe linux_sys::preadv2(f, unsafe &iov, 1, off, 0)
        if v == -(posix_errno::ENOSYS as isize) {
            say("preadv2 ENOSYS\n")
        } else if v != 4 || buf[0] != 112 || buf[3] != 114 {
            rc = 24
        }
    }

    unsafe linux_sys::close(f)
    unsafe linux_sys::unlinkat(posix_fcntl::AT_FDCWD, cpath, 0)
    if rc == 0 {
        say("pair ok\n")
    }

    return rc
}
