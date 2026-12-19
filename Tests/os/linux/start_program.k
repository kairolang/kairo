// A program with no C runtime and no C library: start.hh is its entry
// and the raw syscall primitive is its only way to the kernel. It checks
// that argv ends in a null at argv[argc] and that exactly one environment
// string follows it, writes "start <argc> <last argument> <environment>"
// and leaves with 42. The start_<arch>.k tests build it per target and run
// it with two arguments and a one-entry environment.
// Each byte goes out by itself: an array initializer may become a memcpy
// call, and no memcpy is linked.

ffi "c++" import "start.hh" as c

fn put(s: unsafe *const void, n: usize) -> bool {
    return unsafe c::os::sys3(__NR_write!, 1, c::os::zext(s as usize), c::os::zext(n)) == n as c::os::sarg
}

fn put_byte(b: u8) -> bool {
    var one = b
    return put(unsafe &one, 1)
}

fn cstr_len(s: unsafe *const void) -> usize {
    var unsafe *p       = unsafe (s as unsafe *const u8)
    var        n: usize = 0
    while unsafe p[n] != 0 {
        n += 1
    }

    return n
}

fn main() -> i32 {
    var        argc   = c::os::start_argc
    var unsafe **argv = c::os::start_argv
    var unsafe **envp = c::os::start_envp
    if argc < 1 || unsafe argv[0] == &null {
        return 11
    }

    if unsafe argv[argc] != &null {
        return 12
    }

    if unsafe envp[0] == &null || unsafe envp[1] != &null {
        return 13
    }

    var unsafe *last = unsafe argv[argc - 1]
    var unsafe *env  = unsafe envp[0]
    if !put_byte(115)
        || !put_byte(116)
        || !put_byte(97)
        || !put_byte(114)
        || !put_byte(116)
        || !put_byte(32) {
        return 14
    }

    if !put_byte(48 + argc as u8) || !put_byte(32) || !put(last, cstr_len(last)) || !put_byte(32) {
        return 14
    }

    if !put(env, cstr_len(env)) || !put_byte(10) {
        return 14
    }

    return 42
}

@handler(crash)
fn on_crash(msg: *const u8, len: usize, code: i32) -> ! {
    while true { }
}
