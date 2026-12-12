"""The manifest of Scripts/os_gen.py: which headers each os family reads, which targets it is
harvested on, and how a defining header maps to an area (the module os::<family>::<area>).

Hand-kept. Nothing here is derived; the generator derives everything else from the headers.
"""

# A family's headers, as the C headers include them. The harvest includes each one guarded by
# __has_include, so one list serves every member target and a header a target lacks defines nothing.
HEADERS = {
    "posix": ["errno.h", "signal.h", "sys/mman.h", "sys/types.h", "dirent.h", "dlfcn.h", "fcntl.h", "netdb.h",
              "netinet/in.h", "netinet/tcp.h", "poll.h", "pthread.h", "spawn.h", "stddef.h", "stdint.h", "stdio.h",
              "stdlib.h", "sys/file.h", "sys/ioctl.h", "sys/resource.h", "sys/socket.h", "sys/stat.h", "sys/time.h",
              "sys/uio.h", "sys/un.h", "sys/utsname.h", "sys/wait.h", "termios.h", "time.h", "unistd.h"],
    "linux": ["features.h", "sched.h", "sys/auxv.h", "sys/epoll.h", "sys/eventfd.h", "sys/random.h", "sys/syscall.h",
              "sys/sysinfo.h", "sys/timerfd.h"],
    "darwin": ["sys/event.h", "sys/sysctl.h", "mach-o/dyld.h", "sys/random.h"],
    "freebsd": ["sys/event.h", "sys/sysctl.h", "pthread_np.h", "sys/cpuset.h", "sys/procdesc.h", "sys/random.h",
                "sys/umtx.h"],
    "netbsd": ["sys/event.h", "sys/sysctl.h", "sys/futex.h", "sys/random.h", "sys/syscall.h"],
    "windows": ["winsock2.h", "ws2tcpip.h", "mswsock.h", "windows.h", "winternl.h", "bcrypt.h", "synchapi.h",
                "stddef.h", "stdlib.h", "errno.h", "signal.h"],
    "wasi": ["wasi/api.h", "errno.h", "fcntl.h", "unistd.h", "sys/stat.h", "dirent.h", "sys/socket.h", "netinet/in.h",
             "netinet/tcp.h", "netdb.h", "poll.h"],
    # UEFI's headers are the share's EDK2 input: Uefi.h and every protocol and GUID header (HEADER_GLOBS)
    "uefi": ["Uefi.h"],
}
# A family whose header list is also every file of the share matching these globs (relative to the input dir),
# minus `skip`: the PI firmware-volume and MM headers need PI types Uefi.h does not bring.
HEADER_GLOBS = {"uefi": {"input": "edk2/Include", "take": ["Protocol/*.h", "Guid/*.h"],
                         "skip": ["Protocol/RestEx.h", "Protocol/MmAccess.h", "Protocol/FirmwareVolumeBlock.h",
                                  "Protocol/FirmwareVolume2.h"]}}
# A define is `name: value`, or `name: (value, unless)` to leave it out where the macro `unless` is defined: wasi/api.h
# picks wasip1 only when told, and a preview 2 target must not be told.
DEFINES = {"windows": {"NOMINMAX": "1"}, "wasi": {"__wasip1__": ("1", "__wasip2__")}}
# Text after the family's headers. On preview 2, <wasi/wasip1.h> read with __wasip1__ set for its values and types:
# the preview 1 imports sys keeps calling there (wasm-component-ld adapts them), as include/wasi.hh reads it.
EPILOGUE = {"wasi": "#ifdef __wasip2__\n#define __wasip1__ 1\n#include <wasi/wasip1.h>\n#undef __wasip1__\n#endif\n"}

# Posix members. A name every member defines goes to posix; anything else to the families that have it.
POSIX_MEMBERS = ["linux", "darwin", "freebsd", "netbsd"]
FAMILIES = ["posix", "linux", "darwin", "freebsd", "netbsd", "windows", "wasi", "uefi", "legacy"]
# Families whose every name is guarded: macOS and MSVC SDKs are the user's, unseen here, posix's names are all
# guarded (OSGEN-4 A), and a Linux sysroot a user supplies can carry older kernel headers than the share's.
ALWAYS_GUARDED = {"posix", "linux", "darwin", "windows"}   # linux: kernel headers vary with the sysroot a user builds against

# The shim header each family's generated files import (Lib/os/include).
SHIM = {"posix": "posix.hh", "linux": "linux.hh", "darwin": "darwin.hh", "freebsd": "freebsd.hh",
        "netbsd": "netbsd.hh", "windows": "windows.hh", "wasi": "wasi.hh", "uefi": "uefi.hh", "legacy": "uefi.hh"}
# The `defined!` guard that says "this family's constants exist on the target being compiled".
FAMILY_GUARD = {"posix": "defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__)",
                "linux": "defined!(__linux__)", "darwin": "defined!(__APPLE__)", "freebsd": "defined!(__FreeBSD__)",
                "netbsd": "defined!(__NetBSD__)", "windows": "defined!(_WIN32)", "wasi": "defined!(__wasi__)",
                "uefi": "defined!(__UEFI__)", "legacy": "defined!(__UEFI__)"}

# Families that export more than integer macros: the typedefs and enumerators of their headers, and the macros
# that are GUID initializers. Their constants keep the C typedef a macro is cast to (EFI_STATUS is 32 or 64 bits
# wide with the target), read from the harvest's `s`.
TYPES_FROM = {"uefi"}
GUID_TYPE = "EFI_GUID"
# Names such a family never exports: C's own spellings and the compiler's.
TYPE_EXCLUDE = {"VOID", "CONST", "STATIC", "TRUE", "FALSE", "NULL", "IN", "OUT", "OPTIONAL", "EFIAPI", "VA_LIST"}

# os::legacy's EFI 1.x areas are carved out of the uefi harvest: a name EDK2 marks as EFI 1.1's (a comment
# matching LEGACY_MARK right above its definition, or in the header's own description) and the 1.x revision
# numbers. Such a name is os::legacy::efi_<area>::<name> and not os::uefi's.
LEGACY_FROM = "uefi"
LEGACY_MARK = r"EFI ?1\.1"
LEGACY_NAMES = [r"EFI_1_\d+_\w*REVISION"]
LEGACY_AREA_PREFIX = "efi_"
# Families whose folder also holds hand-written areas (os::legacy's BIOS services, os::arch's cpu and thread): the
# generator reads and writes only the files that carry its mark there.
HAND_AREAS = {"legacy", "arch"}

# os::arch::<family>: the processor's own instructions, one area of os::arch per architecture (Lib/os/arch/<family>.k).
# Read from the compiler's intrinsic headers, not a sysroot: `take` are the headers whose functions and function-like
# macros api.txt lists, parsed for `triple`. The shim header (include/arch_<family>.hh) defines, in namespace
# os::arch::<family>, every function the family exports; the generated <family>.k wraps each under `guard`.
ARCH = {"x86": {"triple": "x86_64-linux-musl", "guard": "defined!(__x86_64__) || defined!(__i386__)",
                "take": ["cpuid.h", "xsaveintrin.h"]},
        "arm": {"triple": "aarch64-linux-musl", "guard": "defined!(__aarch64__)", "take": ["arm_acle.h"]}}


# (label, triple, source, family list, arch, libc, glibc release or None). `source` is "ksys" (a
# `ksys build --libc-only` tree) or "kcc" (the target's own sysroot from the share).
def _glibc():
    out = []
    for arch, triple, vers in [("x86_64", "x86_64-linux-gnu", ["2.17", "2.31", "2.42"]),
                               ("i686", "i686-linux-gnu", ["2.17", "2.31", "2.42"]),
                               ("aarch64", "aarch64-linux-gnu", ["2.17", "2.31", "2.42"]),
                               ("armv7", "armv7-linux-gnueabihf", ["2.17", "2.31", "2.42"]),
                               ("riscv64", "riscv64-linux-gnu", ["2.31", "2.42"])]:
        for v in vers:
            out.append((f"gnu-{arch}-{v}", triple, "ksys", ["posix", "linux"], arch, "glibc", v))
    return out


# Arches beyond the five core ones: the newest glibc release, the default where the share has it, and musl. A plain
# name must exist on every arch os::linux builds for, and these differ in ioctl numbers and socket options.
EXTRA_GLIBC = [("aarch64_be", "aarch64_be-linux-gnu", ["2.17", "2.31", "2.42"]),
               ("riscv32", "riscv32-linux-gnu", ["2.42"]),
               ("powerpc", "powerpc-linux-gnu", ["2.31", "2.42"]),
               ("powerpc64", "powerpc64-linux-gnu", ["2.31", "2.42"]),
               ("powerpc64le", "powerpc64le-linux-gnu", ["2.42"]),
               ("s390x", "s390x-linux-gnu", ["2.17", "2.31", "2.42"]),
               ("mips", "mips-linux-gnu", ["2.17", "2.31", "2.42"]),
               ("mipsel", "mipsel-linux-gnu", ["2.17", "2.31", "2.42"]),
               ("mips64", "mips64-linux-gnu", ["2.17", "2.31", "2.42"]),
               ("mips64el", "mips64el-linux-gnu", ["2.17", "2.31", "2.42"]),
               ("loongarch64", "loongarch64-linux-gnu", ["2.42"])]
EXTRA_MUSL = [("aarch64_be", "aarch64_be-linux-musl"), ("armv6", "armv6-linux-musl"), ("thumbv7", "thumbv7-linux-musl"),
              ("riscv32", "riscv32-linux-musl"), ("loongarch64", "loongarch64-linux-musl"),
              ("powerpc", "powerpc-linux-musl"), ("powerpc64", "powerpc64-linux-musl"),
              ("powerpc64le", "powerpc64le-linux-musl"), ("s390x", "s390x-linux-musl"), ("mips", "mips-linux-musl"),
              ("mipsel", "mipsel-linux-musl"), ("mips64", "mips64-linux-musl"), ("mips64el", "mips64el-linux-musl")]


def _extra():
    out = []
    for arch, triple, vers in EXTRA_GLIBC:
        for v in vers:
            out.append((f"gnu-{arch}-{v}", triple, "ksys", ["posix", "linux"], arch, "glibc", v))
    for arch, triple in EXTRA_MUSL:
        out.append((f"musl-{arch}", triple, "ksys", ["posix", "linux"], arch, "musl", None))
    return out


def _musl():
    return [(f"musl-{arch}", triple, "ksys", ["posix", "linux"], arch, "musl", None)
            for arch, triple in [("x86_64", "x86_64-linux-musl"), ("i686", "i686-linux-musl"),
                                 ("aarch64", "aarch64-linux-musl"), ("armv7", "armv7-linux-musleabihf"),
                                 ("riscv64", "riscv64-linux-musl")]]


TARGETS = _glibc() + _musl() + _extra() + [
    ("macos-x86_64", "x86_64-apple-macosx", "kcc", ["posix", "darwin"], "x86_64", "darwin", None),
    ("macos-arm64", "arm64-apple-macosx", "kcc", ["posix", "darwin"], "arm64", "darwin", None),
    ("freebsd-x86_64", "x86_64-unknown-freebsd", "kcc", ["posix", "freebsd"], "x86_64", "freebsd", None),
    ("freebsd-aarch64", "aarch64-unknown-freebsd", "kcc", ["posix", "freebsd"], "aarch64", "freebsd", None),
    ("freebsd-15.1-x86_64", "x86_64-unknown-freebsd15.1", "api", ["posix", "freebsd"], "x86_64", "freebsd", "15.1"),
    ("freebsd-15.1-aarch64", "aarch64-unknown-freebsd15.1", "api", ["posix", "freebsd"], "aarch64", "freebsd", "15.1"),
    ("netbsd-x86_64", "x86_64-unknown-netbsd", "kcc", ["posix", "netbsd"], "x86_64", "netbsd", None),
    ("windows-gnu-x86_64", "x86_64-windows-gnu", "kcc", ["windows"], "x86_64", "mingw", None),
    ("windows-msvc-x86_64", "x86_64-windows-msvc", "kcc", ["windows"], "x86_64", "msvc", None),
    ("windows-gnu-i686", "i686-windows-gnu", "kcc", ["windows"], "i686", "mingw", None),
    ("windows-gnu-aarch64", "aarch64-windows-gnu", "kcc", ["windows"], "aarch64", "mingw", None),
    ("windows-gnu-armv7", "armv7-windows-gnu", "kcc", ["windows"], "armv7", "mingw", None),
    ("windows-msvc-i686", "i686-windows-msvc", "kcc", ["windows"], "i686", "msvc", None),
    ("windows-msvc-aarch64", "aarch64-windows-msvc", "kcc", ["windows"], "aarch64", "msvc", None),
    ("wasi-wasm32", "wasm32-wasi", "kcc", ["wasi"], "wasm32", "wasi", None),
    ("wasip2-wasm32", "wasm32-wasip2", "kcc", ["wasi"], "wasm32", "wasi", None),
    ("uefi-x86_64", "x86_64-unknown-uefi", "kcc", ["uefi"], "x86_64", "uefi", None),
    ("uefi-i686", "i686-unknown-uefi", "kcc", ["uefi"], "i686", "uefi", None),
    ("uefi-aarch64", "aarch64-unknown-uefi", "kcc", ["uefi"], "aarch64", "uefi", None),
    ("uefi-riscv64", "riscv64-unknown-uefi", "kcc", ["uefi"], "riscv64", "uefi", None),
    ("uefi-loongarch64", "loongarch64-unknown-uefi", "kcc", ["uefi"], "loongarch64", "uefi", None),
]


# A release above a family's floor whose headers no build reads (source "api": the floor's ksys tree with its headers
# swapped for the share's <family>/<release>/<arch>/usr/include). It is harvested with its family's headers plus
# `headers`, and votes on nothing: a name `take` matches that no floor target of the family defines goes to the family
# unguarded, with the value the release gives it, for code that calls it behind a run-time probe (Lib/sys/FLOORS).
API_RELEASES = {"freebsd": {"headers": ["sys/inotify.h", "sys/syscall.h"], "take": r"IN_\w+|SYS_inotify_\w+"}}


def is_api(t):
    return t[2] == "api"


def member_family(label):
    """The os family a target's own names belong to besides posix."""
    return next(f for f in TARGETS if f[0] == label)[3][-1]


# --- names that are never emitted ------------------------------------------------------------------------------
# A name with a lowercase letter, a `__`, or a leading `_` (but the _SC_/_PC_/_CS_ families, renamed) is out. Beyond
# those rules, these are exact exclusions with the reason.
EXCLUDE_EXACT = {
    # not integer constants from glibc 2.34 (sysconf calls); the integer-on-every-defining-target rule drops them
    # where they are not integers, and these two stay out everywhere so a 2.31 target does not bring them back
    "MINSIGSTKSZ": "sysconf() call from glibc 2.34",
    "SIGSTKSZ": "sysconf() call from glibc 2.34",
    "PF_NON_TEMPORAL_LEVEL_ALL": "empty body on i686 mingw", "PF_TEMPORAL_LEVEL_1": "empty body on i686 mingw",
    "NULL": "a null pointer constant: `null` is a Kairo keyword, so the value header cannot name it",
    # glibc marks these macros deprecated: expanding one warns (C001W) wherever it is read
    "AI_IDN_ALLOW_UNASSIGNED": "deprecated by glibc", "AI_IDN_USE_STD3_ASCII_RULES": "deprecated by glibc",
    "NI_IDN_ALLOW_UNASSIGNED": "deprecated by glibc", "NI_IDN_USE_STD3_ASCII_RULES": "deprecated by glibc",
}
EXCLUDE_PATTERNS = [
    (r"(S?CHAR|SHRT|INT|LONG|LLONG|SSIZE)_MIN", "C limit: --emit-headers writes the negation of an out-of-range cast, which C++ rejects"),
    (r"F_FS[A-Z_]*", "NetBSD fs-ctl command bits: F_FSCTL is (int)0x80000000, read back as 2147483648"),
]
RENAME_PREFIXES = ("_SC_", "_PC_", "_CS_", "__WASI_")        # emitted without the leading underscore (and __WASI_)
# Reserved names taken anyway, under these Kairo names: glibc's release, which a module tests at compile time (a
# program never runs on a glibc older than the one it was built against).
# A syscall number taken from an API_RELEASES header is upper-cased the same way.
RENAME_EXACT = {"__GLIBC__": "GLIBC", "__GLIBC_MINOR__": "GLIBC_MINOR",
                "SYS_inotify_add_watch_at": "SYS_INOTIFY_ADD_WATCH_AT", "SYS_inotify_rm_watch": "SYS_INOTIFY_RM_WATCH"}

# Names a user may not declare in Kairo or that clash with a Kairo keyword: none of the uppercase names does, so the
# list is empty; the lowercase rule already removed `interface`, `delete` and the rest.
KAIRO_RESERVED = set()

# --- areas ------------------------------------------------------------------------------------------------------
# A name's area is the normalised stem of the header that defines it (`bits/fcntl-linux.h` and `sys/fcntl.h` are both
# `fcntl`; `um/winuser.h` is `winuser`): the file is os/<family>/<area>.k and the public path
# os::<family>::<area>::<name>. A target's votes decide when its headers disagree. An area of fewer than MIN_AREA_NAMES
# names joins `misc`; one of more than MAX_AREA_NAMES is split by the first word of the name.
AREA_STRIP = [r"^_*header_", r"[-_]linux$", r"[-_]common$", r"[-_]generic$", r"[-_]base$", r"[-_]struct$", r"^bits_?"]
RESERVED_STEMS = {"sys", "libc", "types", "nr", "module", "misc", "shim", "api", "consts",     # hand-written or fixed names
                  # a Kairo keyword cannot name a module (netinet/in.h, net/if.h)
                  "in", "if", "else", "for", "while", "fn", "type", "let", "var", "import", "struct", "enum", "interface",
                  "match", "return", "break", "continue", "as", "is", "not", "and", "or", "eval", "pub", "priv", "prot",
                  "impl", "const", "static", "async", "await", "try", "catch", "defer", "unsafe", "extern", "ffi", "loop",
                  "self", "super", "true", "false", "null", "new", "delete", "default", "where", "yield", "ref", "move"}
DEFAULT_AREA = "misc"
MIN_AREA_NAMES = 40
# Areas that stay their own file below MIN_AREA_NAMES: the protocols sys::net drives on UEFI, each named for its header.
KEEP_AREAS = {"uefi": {"tcp4", "tcp6", "udp4", "udp6", "dns4", "dns6", "ip4config2"}}
MAX_AREA_NAMES = 3000
MIN_SPLIT_WORD = 150      # a first word of fewer names shares `<area>_misc`
# Names the generator takes besides the lowercase/`__` rules: a prefix that is stripped from the Kairo name.
WASI_PREFIX = "__WASI_"
# Only names defined in a file matching this regex are taken, per family (wasi/api.h includes the C library).
ONLY_FROM = {"wasi": r"wasi/wasip1\.h|/(__errno_values|__mode_t|__seek|__header_(fcntl|unistd|sys_stat|dirent|sys_socket"
                    r"|netinet_in|poll)|netdb|netinet/tcp)\.h$",
             "uefi": r"/include/(?!Library/)"}     # EDK2's Library/ headers are its own helper libraries' API

# --- the syscall number table -----------------------------------------------------------------------------------
# (Kairo name, [table names]): the first candidate the ABI defines wins; -1 where none does. A WIDE name lists the
# time64 or 64-bit-offset form first and the plain call last, and the plain call is taken only on an ABI with 64-bit
# registers: on a 32-bit ABI it takes a 32-bit time_t or off_t the wrappers do not pass.
NR_CHAINS = [('READ', ['read']), ('WRITE', ['write']), ('CLOSE', ['close']), ('DUP3', ['dup3']), ('FCNTL', ['fcntl64', 'fcntl']),
 ('CLOSE_RANGE', ['close_range']), ('MUNMAP', ['munmap']), ('MPROTECT', ['mprotect']), ('MADVISE', ['madvise']),
 ('MREMAP', ['mremap']), ('OPENAT', ['openat']), ('PREAD64', ['pread64']), ('PWRITE64', ['pwrite64']),
 ('READV', ['readv']), ('WRITEV', ['writev']), ('PREADV2', ['preadv2']), ('PWRITEV2', ['pwritev2']),
 ('FSYNC', ['fsync']), ('FDATASYNC', ['fdatasync']), ('FTRUNCATE', ['ftruncate64', 'ftruncate']),
 ('FALLOCATE', ['fallocate']), ('STATX', ['statx']), ('GETDENTS64', ['getdents64']), ('RENAMEAT2', ['renameat2']),
 ('UNLINKAT', ['unlinkat']), ('MKDIRAT', ['mkdirat']), ('SYMLINKAT', ['symlinkat']), ('LINKAT', ['linkat']),
 ('READLINKAT', ['readlinkat']), ('FCHMODAT', ['fchmodat']), ('FCHOWNAT', ['fchownat']),
 ('UTIMENSAT', ['utimensat_time64', 'utimensat']), ('FACCESSAT', ['faccessat']), ('FACCESSAT2', ['faccessat2']),
 ('FLOCK', ['flock']), ('COPY_FILE_RANGE', ['copy_file_range']), ('SENDFILE', ['sendfile64', 'sendfile']),
 ('GETCWD', ['getcwd']), ('CHDIR', ['chdir']), ('FCHDIR', ['fchdir']), ('UMASK', ['umask']), ('PIPE2', ['pipe2']),
 ('EPOLL_CREATE1', ['epoll_create1']), ('EPOLL_CTL', ['epoll_ctl']), ('EPOLL_PWAIT', ['epoll_pwait']),
 ('EPOLL_PWAIT2', ['epoll_pwait2']), ('EVENTFD2', ['eventfd2']), ('TIMERFD_CREATE', ['timerfd_create']),
 ('TIMERFD_SETTIME', ['timerfd_settime64', 'timerfd_settime']),
 ('TIMERFD_GETTIME', ['timerfd_gettime64', 'timerfd_gettime']), ('PPOLL', ['ppoll_time64', 'ppoll']),
 ('FUTEX', ['futex_time64', 'futex']), ('CLOCK_GETTIME', ['clock_gettime64', 'clock_gettime']),
 ('CLOCK_GETRES', ['clock_getres_time64', 'clock_getres']),
 ('CLOCK_NANOSLEEP', ['clock_nanosleep_time64', 'clock_nanosleep']), ('GETRANDOM', ['getrandom']),
 ('SOCKET', ['socket']), ('SOCKETPAIR', ['socketpair']), ('BIND', ['bind']), ('LISTEN', ['listen']),
 ('ACCEPT4', ['accept4']), ('CONNECT', ['connect']), ('GETSOCKNAME', ['getsockname']), ('GETPEERNAME', ['getpeername']),
 ('SENDTO', ['sendto']), ('RECVFROM', ['recvfrom']), ('SENDMSG', ['sendmsg']), ('RECVMSG', ['recvmsg']),
 ('SENDMMSG', ['sendmmsg']), ('RECVMMSG', ['recvmmsg_time64', 'recvmmsg']), ('SHUTDOWN', ['shutdown']),
 ('SETSOCKOPT', ['setsockopt']), ('GETSOCKOPT', ['getsockopt']), ('GETPID', ['getpid']), ('GETTID', ['gettid']),
 ('GETPPID', ['getppid']), ('KILL', ['kill']), ('TGKILL', ['tgkill']), ('WAIT4', ['wait4']), ('WAITID', ['waitid']),
 ('PIDFD_OPEN', ['pidfd_open']), ('PIDFD_SEND_SIGNAL', ['pidfd_send_signal']), ('EXECVE', ['execve']),
 ('EXIT_GROUP', ['exit_group']), ('PRLIMIT64', ['prlimit64']), ('SCHED_YIELD', ['sched_yield']),
 ('SCHED_GETAFFINITY', ['sched_getaffinity']), ('SCHED_SETAFFINITY', ['sched_setaffinity']), ('IOCTL', ['ioctl']),
 ('UNAME', ['uname']), ('SYSINFO', ['sysinfo']), ('RT_SIGACTION', ['rt_sigaction']),
 ('RT_SIGPROCMASK', ['rt_sigprocmask']), ('SIGALTSTACK', ['sigaltstack'])]
NR_WIDE = {'CLOCK_GETRES', 'CLOCK_GETTIME', 'CLOCK_NANOSLEEP', 'FCNTL', 'FTRUNCATE', 'FUTEX', 'PPOLL', 'RECVMMSG', 'SENDFILE',
 'TIMERFD_GETTIME', 'TIMERFD_SETTIME', 'UTIMENSAT'}
# numbers whose argument encoding the shim owns, read from it: (Kairo name, shim constexpr)
NR_SHIM = [('MMAP', 'nr_mmap'), ('LSEEK', 'nr_lseek')]
NR_SKIP = {"mmap", "lseek"}      # the shim names above stand for these
ABI_64 = {"x86_64", "x32", "arm64", "riscv64", "loongarch64", "mips_n64", "mips_n32", "powerpc64", "s390x", "sparc64"}
ABI_GUARD = {
    "x86_64": "defined!(__x86_64__) && !defined!(__ILP32__)", "x32": "defined!(__x86_64__) && defined!(__ILP32__)",
    "i386": "defined!(__i386__)", "arm": "defined!(__arm__)", "arm64": "defined!(__aarch64__)",
    "riscv64": "defined!(__riscv) && defined!(__LP64__)", "riscv32": "defined!(__riscv) && !defined!(__LP64__)",
    "loongarch64": "defined!(__loongarch64)",
    "mips_o32": "defined!(__mips__) && !defined!(__mips64)", "mips_n32": "defined!(__mips64) && !defined!(__LP64__)",
    "mips_n64": "defined!(__mips64) && defined!(__LP64__)",
    "powerpc": "defined!(__powerpc__) && !defined!(__powerpc64__)", "powerpc64": "defined!(__powerpc64__)",
    "s390x": "defined!(__s390x__)", "sparc64": "defined!(__sparc__) && defined!(__arch64__)",
}

# --- kernel struct sizes pinned by static_assert in include/linux_layout.hh ---------------------------------------
# struct names (uapi spelling) whose size and alignment every Linux libc agrees on per arch; a struct the libcs
# disagree on is left out of the pins and listed in the report.
LAYOUT_STRUCTS = ["statx", "epoll_event", "sockaddr_un", "sockaddr_in", "sockaddr_in6", "sockaddr_storage", "iovec", "msghdr",
                  "cmsghdr", "linger", "winsize", "utsname", "ucred", "flock", "dirent64", "rlimit64", "pollfd", "timespec"]

# Names defined in these files are the C language's own limits (INT32_MAX, WINT_MIN), not the OS's: std::ctypes has them.
EXCLUDE_FILES = r"(^|/)[\w-]*(stdint|wchar)[\w-]*\.h$"

# Names that cannot be the lowercase spelling of a value-header constant (C++ or Kairo keywords): `_` is appended.
VALUE_KEYWORDS = {"alignas", "alignof", "and", "asm", "auto", "bool", "break", "case", "catch", "char", "class", "compl",
                  "concept", "const", "constexpr", "continue", "decltype", "default", "delete", "do", "double", "else", "enum",
                  "explicit", "export", "extern", "false", "float", "for", "friend", "goto", "if", "inline", "int", "long",
                  "mutable", "namespace", "new", "noexcept", "not", "nullptr", "operator", "or", "private", "protected",
                  "public", "register", "requires", "return", "short", "signed", "sizeof", "static", "struct", "switch",
                  "template", "this", "throw", "true", "try", "typedef", "typeid", "typename", "union", "unsigned", "using",
                  "virtual", "void", "volatile", "while", "xor", "null", "fn", "let", "var", "type", "import", "module",
                  "in", "is", "as", "match", "eval", "pub", "priv", "prot", "self", "super", "impl", "async", "await",
                  "defer", "unsafe", "ffi", "loop", "yield", "where", "ref", "move", "interface", "major", "minor"}
