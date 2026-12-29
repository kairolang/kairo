"""The sys generator's own tests: the readers, the resolution rules and the emitter on the fixture tree, and every
error the generator reports, each on a copy of the fixture with one line changed."""

import re
import shutil
import tempfile
from pathlib import Path

from gen import sys_gen_emit
from gen.sys_gen_emit import Gen, chain, rewrite
from gen.sys_gen_model import (Family, GenError, Tiers, parse_attrs, parse_candidate, parse_outcome, read_floors, read_source,
                           split_top)

# (file under the fixture, text to find, its replacement, what the error must say)
ERRORS = [
    # coverage and specificity
    ("sys/handle.k", "//@ else:    nop\n", "", "'close' has no backend for wasi"),
    ("sys/handle.k", "//@ posix:   close(h)\n", "//@ posix:   close(h)\n//@ posix:   close(h)\n", "both name 'linux' with the same specificity"),
    ("sys/handle.k", "//@ else:    nop\n", "//@ else:    nop\n//@ wasi, legacy, freestanding: nop\n", "used by no target"),
    ("sys/handle.k", "//@ posix:   close(h)\n", "//@ posix:   close(h)\n//@ wasi:    unavailable \"no\" | nop\n", "'unavailable' stands alone on its line"),
    ("sys/handle.k", "//@ posix:   close(h)\n", "eval if backend!(dos) {\n}\n//@ posix:   close(h)\n", "backend!(dos): 'dos' is not a backend of TIERS"),
    # names
    ("sys/handle.k", "//@ posix:   close(h)", "//@ posix:   shut(h)", "no candidate of this line exists on linux"),
    ("sys/fs.k", "statx(AT_FDCWD, path", "statx(AT_NOWHERE, path", "constant 'AT_NOWHERE' is not defined for linux"),
    ("os/posix/api.attrs", "[default]       @errno\n", "", "(posix::libc) has no capture in api.attrs"),
    ("os/posix/api.attrs", "close           @eintr(done)", "close           @eintr(hand)", "@eintr(hand): this backend must be 'hand'"),
    ("os/posix/api.attrs", "getenv          @opt", "getenv          @optional", "unknown attribute '@optional'"),
    ("os/posix/api.attrs", "getenv          @opt", "getenv          @opt @null", "more than one capture"),
    ("os/posix/api.attrs", "getenv          @opt", "getnev          @opt", "'getnev' is not a function of api.txt"),
    # arguments and results
    ("sys/handle.k", "pub inline fn read(h: RawHandle,", "pub inline fn read(h: bool,", "no conversion from 'bool' to 'i32' on linux"),
    ("sys/handle.k", "panic(FsError!) -> usize", "panic(FsError!) -> bool", "no conversion from 'isize' to 'bool'"),
    ("os/windows/api.attrs", " @sized(needed)", "", "'out buf[]' needs @sized on 'GetEnvironmentVariableW'"),
    ("sys/env.k", "//@ else:    => null", "//@ else:    => null\n//@ netbsd:  getenv(name, cap)", "no candidate of this line exists on netbsd"),
    ("sys/tty.k", "//@ else:    => h.value <= 2", "//@ else:    => null", "'=> null' is for a function returning 'T?'"),
    ("sys/handle.k", "//@ uefi:    Read(h, out n = buf.size(), buf.data())", "//@ uefi:    Read(h, out n = buf.size(), buf.data()); on EFI_NOT_FOUND => buf.size()",
     "an outcome reads the @inout parameter 'buf'"),
    # candidates and floors
    ("sys/fs.k", "//@+         | newfstatat(AT_FDCWD, path, out, 0)\n", "", "every candidate is newer than the floor of linux"),
    ("os/posix/api.attrs", "getenv          @opt", "getenv          @opt\nstat            @since(99.0)", "every candidate is newer than the floor of darwin"),
    ("sys/fs.k", "//@ posix:   stat(path, out)", "//@ posix:   [5] getentropy(path, out) | stat(path, out)",
     "no conversion from 'OsStr' to 'unsafe *void' on darwin"),
    # outcomes
    ("sys/env.k", "//@ on any => crash\n", "", "has no panic set and 'GetEnvironmentVariableW' can fail on windows"),
    ("sys/env.k", "//@ on any => crash", "//@ on any => raise", "'on any => raise' in 'get', which has no panic set"),
    ("sys/handle.k", "on ERROR_BROKEN_PIPE => 0", "on would_block => 0", "'on would_block' is for a function returning 'T?'"),
    ("sys/handle.k", "on ERROR_BROKEN_PIPE => 0", "on ERROR_NO_SUCH => 0", "'ERROR_NO_SUCH' is defined on none of this line's targets"),
    ("sys/handle.k", "//@ windows: CloseHandle(h)", "//@ windows: CloseHandle(h); on ERROR_BROKEN_PIPE => 0", "'close' returns nothing"),
    ("sys/handle.k", "//@ windows: CloseHandle(h)", "//@ windows: CloseHandle(h); on any => check seen()", "'on any' gives the result"),
    # hand, panic sets, meta lines
    ("sys/fs.k", "priv fn metadata_uefi(path: OsStr) panic(FsError!) -> Metadata {", "priv fn metadata_uefi(path: OsStr) -> Metadata {",
     "'hand' needs 'priv fn metadata_uefi(path: OsStr) panic(FsError!) -> Metadata' in this file"),
    ("sys/handle.k", "pub inline fn close(@move h: Handle) panic(FsError!)", "pub inline fn close(@move h: Handle) panic(NotFound, IoError)",
     "names its panic set as one macro"),
    ("sys/handle.k", "pub inline fn close(@move h: Handle) panic(FsError!)", "pub inline fn close(@move h: Handle) panic(NetError!)",
     "'NetError!' is not one of the named sets"),
    ("sys/handle.k", "pub inline fn close(@move h: Handle) panic(FsError!)", "pub inline fn close(@move h: Handle) panic(FsError!) {\n}",
     "'close' has a body"),
    ("sys/rand.k", "//@ pair fill\npub fn try_fill(@inout buf: [u8;]) panic(FsError!)", "//@ once\npub fn try_fill(@inout buf: [u8;]) panic(FsError!)", "'once' is for a function with no parameter"),
    ("sys/info.k", "//@ once", "//@ pair size", "'pair' needs a panic set"),
    ("sys/info.k", "//@ once", "//@ below 4: small", "'below' belongs to a function with 'cpu' lines"),
    ("sys/scan.k", "//@ below 16: find_byte_scalar", "//@ below 16: find_byte_scalar\n//@ linux: if true => null",
     "an 'if' line belongs to a function with neither 'cpu' lines nor 'once'"),
    ("sys/handle.k", "//@ else:    console_read(h, buf)\n", "//@ else:    console_read(h, buf)\n//@ wasi:    if h.value < 0 => nop\n",
     "'nop' in 'read', which returns 'usize'"),
    ("sys/env.k", "//@ on any => crash", "//@ on any => crash\n//@ windows: if true => raise 1", "'raise' in 'get', which has no panic set"),
    ("sys/fs.k", "//@ posix:   stat(path, out)", "//@ wasi:    if true => null\n//@ posix:   stat(path, out)",
     "this 'if' line reaches no target the function exists on"),
    ("sys/handle.k", "//@ else:    nop\n", "//@ else:    nop\n//@ wasi:    if h\n", "expected '<backends>: if <condition> => <expression>'"),
    ("sys/scan.k", "//@ cpu else:    base\n", "", "'find_byte' has no 'cpu else' line"),
    ("sys/scan.k", "//@ cpu x86_64:  v4 | v3 | v1", "//@ cpu x86_64:  v4 | v3", "no variant at x86_64's lowest level 'v1'"),
    ("sys/scan.k", "//@ cpu x86_64:  v4 | v3 | v1", "//@ cpu x86_64:  v4 | v9", "'v9' is not a level of x86_64"),
    ("sys/scan.k", "//@ cpu x86_64:  v4 | v3 | v1", "//@ cpu x86_64:  v4 | v3 | v1\n//@ cpu x86_64:  v1", "two 'cpu x86_64' lines"),
    ("sys/scan.k", "//@ cpu x86_64:  v4 | v3 | v1", "//@ cpu x86_64   v4 | v3 | v1", "expected 'cpu <architecture>: <level>"),
    ("sys/scan.k", "//@ cpu x86_64:  v4 | v3 | v1", "//@ cpu sparc:   v4 | v3 | v1", "expected 'cpu <architecture>: <level>"),
    ("sys/scan.k", "//@ cpu x86_64:  v4 | v3 | v1", "//@ cpu x86_64:  v4 [cheap] | v3 | v1", "'v4 [cheap]' is not a level of x86_64"),
    ("sys/scan.k", "//@ below 16: find_byte_scalar", "//@ below sixteen: find_byte_scalar", "expected 'below <length>: <function>'"),
    ("sys/scan.k", "pub fn find_byte(hay: [const u8;], needle: u8) -> usize?", "pub fn find_byte(hay: u64, needle: u8) -> usize?",
     "'below' needs a slice parameter to measure"),
    # CPU-level boundaries
    ("sys/scan.k", "pub fn find_byte(hay: [const u8;], needle: u8) -> usize?", "pub fn find_byte(hay: u8x32, needle: u8) -> usize?",
     "'find_byte' is dispatched by CPU level and has 'u8x32' in its signature"),
    ("sys/scan.k", "priv fn find_byte_v4(hay: [const u8;], needle: u8) -> usize?", "priv fn find_byte_v4(hay: __builtin_u8x64, needle: u8) -> usize?",
     "'find_byte_v4' is dispatched by CPU level and has '__builtin_u8x64'"),
    ("sys/scan_v3.k", "return tail_v3(hay, 0, len, needle)", "return tail_v3(hay, min<usize>(0, len), len, needle)", "'min' is called from a file built for CPU level 'v3'"),
    ("sys/scan_v3.k", "return tail_v3(hay, 0, len, needle)", "return helper(hay, len, needle)\n}\n\npriv fn helper(hay: unsafe *const u8, len: usize, needle: u8) -> usize {\n    return len",
     "'helper' is called from a file built for CPU level 'v3'"),
    ("sys/scan_v3.k", "var i = at", "var i = at + text.size()", "'size' is called from a file built for CPU level 'v3'"),
    # kernels stamped per level, dispatch slots and lane templates
    ("sys/kern.k", "//@ cpu x86_64:  v3 | v1", "//@ cpu x86_64:  v3 | v1 counter", "the variant 'counter' is declared neither"),
    ("sys/kern.k", "pub inline fn count(b: [const u8;], x: u8) -> usize", "pub inline fn count(@inout b: [u8;], x: u8) -> usize",
     "a slot takes plain and const parameters only"),
    ("sys/kern_levels.k.in", "/// count, once per level", '@set_file_target("avx2")\n/// count, once per level',
     "a '_levels' kernel has no '@set_file_target' line"),
    ("sys/kern.k", "priv fn count_scalar(b: [const u8;], x: u8) -> usize", "//@ lanes u8\npriv fn count_scalar(b: [const u8;], x: u8) -> usize",
     "a 'lanes' template lives in a '.k.in' file"),
    ("sys/kern_levels.k.in", "//@ lanes u8 128", "//@ lanes u8 96", "a lane vector is 128, 256 or 512 bits"),
    ("sys/kern_levels.k.in", "//@ lanes u8 128", "//@ lanes u7", "'u7' is not a lane type or a lane group"),
    ("sys/kern_levels.k.in", "//@ lanes u8 128", "//@ lanes", "'lanes' names the lane types"),
    ("sys/kern_levels.k.in", "//@ lanes u8 128", "//@ lanes u8 128\n//@ once", "'lanes' stands alone above the item it repeats"),
    ("sys/kern_levels.k.in", "v == __builtin_simd_splat<V>(x)", "v == __builtin_simd_splat<VN>(x)", "'VN' has no meaning for u8x16"),
    ("sys/kern_levels.k.in", "v == __builtin_simd_splat<V>(x)", "v == __builtin_simd_splat<V>(x) && $[nope]", "cannot compute '$[nope]'"),
    # grammar
    ("sys/info.k", "//@ once", "//@ retry", "unknown directive 'retry'"),
    ("sys/info.k", "//@ posix: getpagesize()", "//@ haiku: getpagesize()", "unknown backend 'haiku'"),
    ("sys/info.k", "//@ else:  => 4096", "//@ else:  => if x 1", "is not one expression"),
    ("sys/info.k", "//@ else:  => 4096", "//@ else:  => n = 4096", "is not one expression"),
    ("sys/info.k", "//@ posix: getpagesize()", "//@+ more\n//@ posix: getpagesize()", "'//@+' continues a directive: none is above it"),
    ("sys/info.k", "pub inline fn page_size() -> usize", "const X = 1", "directives must be followed by the function's signature"),
    ("sys/fs.k", "    //@ from posix stat:", "    //@ from windows statvfs: size = f_bsize\n    //@ from posix stat:",
     "'statvfs' is not a type of the os families of windows"),
    ("sys/fs.k", ", S_IFLNK => .Symlink, _ => .Other", ", S_IFLNK => .Symlink", "an enum line needs a constant arm and a '_ =>' arm"),
    ("sys/error.k", "ENOTDIR => kind .NotADirectory, _ => kind .Other", "ENOTDIR => kind .NotADirectory", "a translate line needs a '_ =>' arm"),
    ("sys/os_str.k", "    //@ raw windows: [u16;] = wide_units(self) <- os_string_from_wide(r)\n", "", "no conversion from '[u16;]' to 'OsString?' on windows"),
    # TIERS and FLOORS
    ("sys/TIERS", "backend wasi          wasi ", "backend haiku         wasi ", "unknown backend 'haiku'"),
    ("sys/TIERS", "lost fs wasi, legacy", "lost fs wasi, embedded", "unknown tier 'embedded'"),
    ("sys/FLOORS", "linux/riscv64   4.15", "linux/pdp11     4.15", "unknown architecture 'pdp11'"),
    ("sys/FLOORS", "darwin          11.0", "darwin          eleven", "expected '<backend>[/<arch>] <version>'"),
]


def expect(cond, what):
    if not cond:
        raise AssertionError(what)


def gen(root):
    g = Gen(root / "sys", root / "os")
    return g, g.tree()


def text(tree, rel):
    return "\n".join(ln for ln, _ in tree[rel])


def run(fixtures: Path):
    # the readers
    expect(split_top("a(b, c), d || e | f", ",") == ["a(b, c)", "d || e | f"], "split_top: commas")
    expect(split_top("a | b || c | f(x | y)", "|") == ["a", "b || c", "f(x | y)"], "split_top: a single bar only")
    expect(split_top('a; "b; c"; d', ";") == ["a", '"b; c"', "d"], "split_top: strings")
    expect(parse_attrs("@eintr(retry) @sized(code(ERANGE)) @neg", "f", 1) == {"eintr": "retry", "sized": "code(ERANGE)", "neg": ""},
           "parse_attrs")
    c = parse_candidate("f", 1, "[5] sys::statx(AT_FDCWD, path, out, out n = 3, out buf[], cap) => r == 0")
    expect((c.cost, c.name, c.expr, len(c.args)) == (5, "sys::statx", "r == 0", 6), "parse_candidate")
    o = parse_outcome("f", 1, ["windows"], "on EAGAIN | EWOULDBLOCK => null")
    expect((o.codes, o.result) == (["EAGAIN", "EWOULDBLOCK"], "null"), "parse_outcome")
    expect(rewrite('a.b + b::c + c::d + "b" + b', lambda n, x, y: "X" if n == "b" else None) == 'a.b + b::c + c::d + "b" + X',
           "rewrite skips members, paths and strings")
    expect(chain([("A", ["x"]), ("B", ["y"])], ["z"]) == ["eval if A {", "    x", "} else if B {", "    y", "} else {", "    z", "}"], "chain")
    linux = Family("linux", fixtures / "os" / "linux")
    expect(linux.fns["statx"][0].attrs == {"neg": "", "since": "4.11", "probe": "enosys, eperm"}, "api.attrs: area default and own")
    expect(linux.fns["read"][0].area == "sys" and linux.consts["STATX_BTIME"] == ("fcntl", "u32"), "api.txt: areas")
    posix = Family("posix", fixtures / "os" / "posix")
    expect(posix.fns["getenv"][0].capture == "opt", "api.attrs: a capture replaces the default")
    tiers = Tiers.read(fixtures / "sys" / "TIERS")
    expect(tiers.targets("fs") == ["linux", "darwin", "freebsd", "netbsd", "windows", "uefi"], "TIERS: lost tiers")
    expect(read_floors(fixtures / "sys" / "FLOORS", tiers)["linux"] == {"": (3, 2), "riscv64": (4, 15)}, "FLOORS")
    src = read_source(fixtures / "sys" / "fs.k", "fs")
    md = src.functions[0]
    expect((md.name, md.panic, md.ret, len(md.lines), len(md.lines[0].candidates)) == ("metadata", "FsError", "Metadata", 3, 2),
           "read_source: a continued line is one directive")
    expect([d.kind for d in src.types] == ["enum", "from", "from", "flags", "flags", "flags"], "read_source: type directives")

    # resolution and the emitter, on the fixture
    g, tree = gen(fixtures)
    info = g.info
    call = lambda fn, t: [c["call"] for c in info[fn][t]["cands"]]
    expect(call(("handle", "read"), "linux") == ["linux::sys::read"], "a raw Linux syscall is cheaper than libc")
    expect(call(("handle", "read"), "darwin") == ["posix::libc::read"], "posix covers darwin through libc")
    expect(call(("handle", "read"), "wasi") == ["standin::console::console_read"], "else reaches a stand-in")
    expect(call(("fs", "metadata"), "linux") == ["linux::sys::statx", "linux::sys::newfstatat"], "a newer candidate is probed first")
    expect(call(("fs", "metadata"), "linux/riscv64") == ["linux::sys::statx"], "a floor at or above @since needs no probe")
    expect("wasi" not in info[("fs", "metadata")], "a lost module has no backend")
    handle, fs, env = text(tree, "handle.k"), text(tree, "fs.k"), text(tree, "env.k")
    err = text(tree, "error.k")
    expect("prot fn translate(code: i32) -> Translated = match code {" in err
           and "        case os_posix_errno::EACCES,\n             os_posix_errno::EPERM => cond_of(Cond::PermissionDenied)\n" in err,
           "translate: one match, several labels one to a line")
    expect("    priv eval ERROR_BROKEN_PIPE: i32 = os_windows_winerror::ERROR_BROKEN_PIPE as i32\n" in err
           and "        case ERROR_BROKEN_PIPE => kind_of(ErrorKind::BrokenPipe)\n" in err,
           "translate: a label of another type than the code is a typed constant, a pattern holds no cast")
    sys_gen_emit.SAME_VALUE["linux"] = [frozenset({"EACCES", "EPERM"})]
    try:
        err = text(gen(fixtures)[1], "error.k")
    finally:
        del sys_gen_emit.SAME_VALUE["linux"]
    expect("eval if defined!(__linux__) {\n    prot fn translate" in err and "os_posix_errno::EACCES => cond_of(Cond::PermissionDenied)" in err
           and err.count("os_posix_errno::EPERM") == 1, "translate: a name repeating an earlier one's value is left out on that target only")
    for want, where, what in [
        ("            cold::fs_neg_trap_intr(r)\n        }", handle, "retry: the shared cold function returns only to loop"),
        ("const a1n = cold::clamp_max(buf.size(), os_posix_fcntl::INT_MAX as usize)", handle, "@maxlen on its target only"),
        ("const a0 = Handle::release(h).value as i32", handle, "a @move handle is released once, before the call"),
        ("if code == os_windows_winerror::ERROR_BROKEN_PIPE as i32 { return 0 }", handle, "an `on` line is tested in the cold function"),
        ("if probe_statx != 2 {", fs, "a probed candidate reads its flag"),
        ("cold::probe_eperm(r0) && cold::probe_blocked(unsafe os_linux_sys::statx(0, &null, 0, 0, &null))", fs, "the EPERM confirm call"),
        ("return metadata_probe_linux_statx(r, path)", fs, "a probed call learns its flag out of line"),
        ('compile_error!("fs does not exist on wasi: the fixture gives it no file system")', fs, "a lost tier fails the build"),
        ("unsafe os_windows_sys::SetLastError(0)", env, "@clear resets the last error before the call"),
        ("buf_cap = (r as usize) + 1", env, "@sized(needed) grows to the size asked for"),
        ("if r == &null { return null }", env, "@opt: no value is null"),
        ('crash!(f"env::get: GetEnvironmentVariableW failed ({code})")', env, "on any => crash writes the message"),
        ("} else if cpu::BASELINE_LEVEL >= 2 {\n            return find_byte_v3(hay, needle)", text(tree, "scan.k"), "cpu: the best variant of the baseline"),
        ("eval if defined!(__x86_64__) && cpu::BASELINE_LEVEL >= 2 {\n    /// The index", text(tree, "scan_v3.k"),
         "a per-level file exists only at or above its level"),
        ("\n@init_priority(300)\nstatic page_size_once: usize = page_size_init()", text(tree, "info.k"),
         "a once value is its own module's global, set at priority 300"),
        ('@set_file_target("arch=x86-64-v3")\n\nimport module::cpu\n\neval if defined!(__x86_64__) {', text(tree, "kern_v3.k"),
         "a stamped copy carries its level's target line and needs the architecture only"),
        ("    pub fn count_v3(b: [const u8;], x: u8) -> usize {", text(tree, "kern_v3.k"), "a stamped copy's functions are renamed per level"),
        ("priv fn lanes_u8x16_v3(v: __builtin_u8x16, x: u8) -> u32", text(tree, "kern_v3.k"), "a lanes item is expanded before stamping"),
        ("eval if cpu::DISPATCH {\n                const f = __builtin_atomic_load(const &count_slot, MemoryOrder::Relaxed)\n                return unsafe f(b, x)\n"
         "            } else {\n                return unsafe kern_v1::count_v1(b, x)",
         text(tree, "kern.k"), "below the cheaper level the call goes through the slot, read atomically, where the build dispatches"),
        ("__builtin_atomic_store(&count_slot, f, MemoryOrder::Relaxed)", text(tree, "kern.k"), "the resolver stores the slot atomically"),
        ("    eval if defined!(__x86_64__) && defined!(__SSE2__) {\n        eval if cpu::BASELINE_LEVEL >= 2", text(tree, "kern.k"),
         "a level's variants exist only where the build has the vector state (not in x86-64 kernel mode)"),
        ("eval if cpu::BASELINE_LEVEL >= 2 {\n            return unsafe kern_v3::count_v3(b, x)", text(tree, "kern.k"),
         "at the cheapest level the call is direct"),
        ("if lv >= 2 { return unsafe kern_v3::count_v3 }\n            return unsafe kern_v1::count_v1", text(tree, "kern.k"),
         "the pick takes the cheapest variant the running CPU has"),
        ("eval if defined!(__aarch64__) && defined!(__ARM_NEON) {\n    import module::kern_neon\n} else if defined!(__x86_64__) && defined!(__SSE2__) {\n"
         "    import module::kern_v1\n    import module::kern_v3\n}",
         text(tree, "kern.k"), "a per-level module is imported on its architecture only"),
        ("return find_byte_v3(hay, needle)", text(tree, "scan.k"), "a variant without its level in the source is called directly, never dispatched"),
    ]:
        expect(want in where, f"emitter: {what}: no '{want}'")
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp) / "fx"
        shutil.copytree(fixtures, root, ignore=shutil.ignore_patterns("golden"))
        f = root / "sys" / "scan_v3.k"
        f.write_text(f.read_text().replace("/// The index", '@set_file_target("arch=x86-64-v3")\n\n/// The index', 1))
        own = text(gen(root)[1], "scan_v3.k")
        expect("eval if defined!(__x86_64__) {" in own
               and own.index('@set_file_target("arch=x86-64-v3")') < own.index("import module::cpu"),
               "a per-level file with a @set_file_target line stays its first item and needs the architecture only")
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp) / "fx"
        shutil.copytree(fixtures, root, ignore=shutil.ignore_patterns("golden"))
        f = root / "sys" / "handle.k"
        f.write_text(f.read_text().replace("//@ posix:   close(h)\n", '//@ posix:   close(h)\n//@ wasi:    unavailable "the fixture says no"\n', 1))
        g2, t2 = gen(root)
        expect([c["call"] for c in g2.info[("handle", "close")]["wasi"]["cands"]] == ["unavailable"],
               "unavailable: the target is in the matrix")
        expect('} else if defined!(__wasi__) {\n    @unavailable("the fixture says no")\n    pub inline fn close(@move h: Handle) panic(FsError!)\n}'
               in text(t2, "handle.k") and "eval if !(defined!(__wasi__)) {" in text(t2, "handle.k"),
               "unavailable: the other targets keep the function, the target gets an @unavailable signature")
        f.write_text(f.read_text().replace('//@ wasi:    unavailable "the fixture says no"\n',
                                           '//@ wasi:    unavailable "the fixture says no"\n//@ legacy:  unavailable "nor here"\n', 1))
        _, t3 = gen(root)
        expect('} else if defined!(__wasi__) {\n    @unavailable("the fixture says no")' in text(t3, "handle.k")
               and '!defined!(__UEFI__) {\n    @unavailable("nor here")' in text(t3, "handle.k"),
               "unavailable: each target's signature gives its own reason")
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp) / "fx"
        shutil.copytree(fixtures, root, ignore=shutil.ignore_patterns("golden"))
        f = root / "sys" / "handle.k"
        f.write_text(f.read_text().replace("//@ else:    nop\n", '//@ else:    unavailable "no stdio here"\n', 1))
        _, t7 = gen(root)
        own, others = text(t7, "handle.k"), "defined!(__linux__) || defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) || defined!(_WIN32) || defined!(__UEFI__)"
        expect(f'eval if !(!({others})) {{\n    @always_inline\n    pub inline fn close' in own
               and f'}} else if !({others}) {{\n    @unavailable("no stdio here")\n    pub inline fn close' in own
               and not re.search(r"\belse\)|\|\| else\b|\(else\b", own),
               "unavailable on the target with no guard: its guard is the negation of the others', never the word else")
        f.write_text(f.read_text() + "\neval if backend!(uefi, legacy) {\n}\neval if backend!(wasi, freestanding) {\n}\n")
        _, t4 = gen(root)
        expect("eval if ((defined!(__UEFI__)) || ((defined!(__i386__)" in text(t4, "handle.k")
               and "eval if !(defined!(__linux__)" in text(t4, "handle.k") and "backend!" not in text(t4, "handle.k"),
               "backend!: hand-written code gets the TIERS guards, the target with none as the others' negation")
        tiers = root / "sys" / "TIERS"
        tiers.write_text(tiers.read_text().replace("backend legacy ", "backend legacy16 legacy defined!(__kairo_env_code16__)\nbackend legacy ", 1))
        f.write_text(f.read_text() + "\neval if backend!(legacy) {\n}\n")
        g5, t5 = gen(root)
        expect("&& !(defined!(__kairo_env_code16__)))) {" in text(t5, "handle.k")
               and [c["call"] for c in g5.info[("handle", "close")]["legacy16"]["cands"]] == ["unavailable"],
               "legacy16: a legacy line covers it, and backend!(legacy) leaves it out")
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp) / "fx"
        shutil.copytree(fixtures, root, ignore=shutil.ignore_patterns("golden"))
        f = root / "sys" / "handle.k"
        f.write_text(f.read_text().replace("//@ else:    console_read(h, buf)\n",
                                           "//@ else:    console_read(h, buf)\n//@ wasi, uefi: if h.value < -1 => 0\n", 1)
                     .replace("//@ else:    nop\n", "//@ else:    nop\n//@ wasi:    if h.value < -1 => forget(h)\n"
                              "//@ uefi:    if h.value < -1 => raise 7\n//@ legacy:  if h.value == -5 => nop\n", 1))
        g6, t6 = gen(root)
        own = text(t6, "handle.k")
        expect("} else if defined!(__wasi__) {\n        if h.value < -1 {\n            return 0\n        }\n        const a0 = h.value" in own
               and "if h.value < -1 {\n            forget(h)\n            return\n        }" in own,
               "if: the statement comes first on the targets it names, before their own call")
        expect("if h.value < -1 {\n            cold::fail_fs(7)\n            return\n        }" in own
               and "if h.value == -5 {\n            return\n        }" in own,
               "if: 'raise' goes through cold's fail function of the panic set, 'nop' returns")
        expect(g6.info[("handle", "read")]["uefi"]["firsts"] == ["if h.value < -1 => 0"]
               and "firsts" not in g6.info[("handle", "read")]["freestanding"]
               and [c["call"] for c in g6.info[("handle", "read")]["wasi"]["cands"]] == ["standin::console::console_read"],
               "if: explain shows it where it applies, and the target keeps its call")
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp) / "fx"
        shutil.copytree(fixtures, root, ignore=shutil.ignore_patterns("golden"))
        f = root / "sys" / "handle.k"
        f.write_text(f.read_text().replace("//@ windows: CloseHandle(h)", "//@ windows: CloseHandle(h); on ERROR_BROKEN_PIPE => check seen()", 1))
        own = text(gen(root)[1], "handle.k")
        expect(re.search(r"ERROR_BROKEN_PIPE as i32 \{\s*seen\(\)\s*\}", own) and "cold::trap_misuse(code)" in own,
               "on CODES => check: the call runs before the trap and the raise, also where nothing is returned")
    expect("once.k" not in tree, "no central init table: a module's once values run only where it is imported")
    plain = text(Gen(fixtures / "sys", fixtures / "os", init_priority=False).tree(), "info.k")
    expect("@init_priority" not in plain and "static page_size_once: usize = page_size_init()" in plain,
           "without the attribute the global keeps the libraries' default priority")
    expect("    } else if defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {" in handle, "targets with one body share a branch")
    expect("defined!(__wasi__)" not in handle, "a body equal to the last branch falls through to it")
    read_line = next(n for n, ln in enumerate(src_lines(fixtures, "sys/handle.k"), 1) if ln.startswith("//@ posix:   read"))
    gen_line = next(src for ln, src in tree["handle.k"] if "os_linux_sys::read" in ln)
    expect(gen_line == read_line, "the line map names the directive a generated line came from")

    # every error, each with its file and line
    for n, (rel, old, new, want) in enumerate(ERRORS):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp) / "fx"
            shutil.copytree(fixtures, root, ignore=shutil.ignore_patterns("golden"))
            body = (root / rel).read_text()
            expect(old in body, f"error case {n}: '{old}' is not in {rel}")
            (root / rel).write_text(body.replace(old, new, 1))
            try:
                gen(root)
            except GenError as e:
                expect(want in e.msg, f"error case {n} ({rel}): expected '{want}', got '{e.msg}'")
                expect(str(root) in e.path and e.line > 0, f"error case {n}: no file and line in '{e}'")
            else:
                raise AssertionError(f"error case {n} ({rel}): expected '{want}', got no error")
    print(f"sys_gen selftest: ok ({len(ERRORS)} error cases)")


def src_lines(fixtures, rel):
    return (fixtures / rel).read_text().splitlines()
