// A GNU ld script in a root's lib_dirs must name files a link finds inside the
// root. lld reads an absolute operand of a script under --sysroot as
// <root><path>, and a bare one beside the script, then on the -L path; -l
// operands are searched like -l. Ubuntu glibc's libm.a names the host path
// /usr/lib/x86_64-linux-gnu/libm-2.31.a, so `ksys validate` fails the root at
// its linker scripts. Scripts/release.py package rewrites such an operand to
// the bare name of the file beside the script when it ships a root, keeps an
// absolute operand that exists inside the root, and stops on one that
// resolves neither way.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: ksys, shell
// RUN: rm -rf %t && mkdir -p %t/root/include %t/root/lib %t/empty
// RUN: printf 'triple = "x86_64-linux-gnu"\nclang_triple = "x86_64-unknown-linux-gnu"\ninclude_dirs = ["include"]\nlib_dirs = ["lib"]\n' > %t/root/SYSROOT.toml
// RUN: cd %t/root/lib && printf '!<arch>\n' > libm-2.31.a && printf '!<arch>\n' > libmvec.a && printf '!<arch>\n' > libc_nonshared.a
// RUN: cd %t/root/lib && printf '\177ELF' > libc.so.6 && printf '\177ELF' > ld-linux-x86-64.so.2 && printf '\177ELF' > libc++.so.1
// RUN: printf '/* GNU ld script\n*/\nOUTPUT_FORMAT(elf64-x86-64)\nGROUP ( /usr/lib/x86_64-linux-gnu/libm-2.31.a /usr/lib/x86_64-linux-gnu/libmvec.a )\n' > %t/root/lib/libm.a
// RUN: printf '/* GNU ld script\n   Use the shared library.  */\nOUTPUT_FORMAT(elf64-x86-64)\nGROUP ( libc.so.6 libc_nonshared.a  AS_NEEDED ( ld-linux-x86-64.so.2 ) )\n' > %t/root/lib/libc.so
// RUN: printf '/* an absolute path inside the root */\nGROUP ( /lib/libc++.so.1 )\nINPUT(-lc++abi)\n' > %t/root/lib/libc++.so
//
// RUN: { %ksys --share %t/empty validate %t/root 2>&1; echo "exit $?"; } | %FileCheck %s --check-prefix=HOST
// HOST: ksys: error [P010E]: validation failed at linker scripts: lib/libm.a names /usr/lib/x86_64-linux-gnu/libm-2.31.a, which is not inside the root
// HOST: exit 3
//
// RUN: cp %t/root/lib/libm.a %t/libm.a.orig && ln %t/root/lib/libm.a %t/libm.a.link
// RUN: python3 -c "import sys; sys.path.insert(0, sys.argv[1]); from release import package as p; from pathlib import Path; print(len(p.fix_ld_scripts(Path(sys.argv[2]))))" %S/../../../Scripts %t/root | %FileCheck %s --check-prefix=FIX
// FIX: [package]   linker script lib/libm.a: host paths made bare names
// FIX-NEXT: 1
// RUN: grep -E 'GROUP|INPUT' %t/root/lib/libm.a %t/root/lib/libc.so %t/root/lib/libc++.so | %FileCheck %s --check-prefix=BARE
// BARE: lib/libm.a:GROUP ( libm-2.31.a libmvec.a )
// BARE-NEXT: lib/libc.so:GROUP ( libc.so.6 libc_nonshared.a  AS_NEEDED ( ld-linux-x86-64.so.2 ) )
// BARE-NEXT: lib/libc++.so:GROUP ( /lib/libc++.so.1 )
// BARE-NEXT: lib/libc++.so:INPUT(-lc++abi)
// The rewrite replaces the file instead of writing through a hard link into
// the tree the root was copied from.
// RUN: cmp %t/libm.a.orig %t/libm.a.link
//
// RUN: { %ksys --share %t/empty validate %t/root 2>&1; echo "exit $?"; } | %FileCheck %s --check-prefix=OK
// OK: structure:    ok
// OK: ksys: error [P009E]: validation needs the share tree
// OK: exit 2
//
// RUN: printf 'GROUP ( libz-gone.so.1 )\n' > %t/root/lib/libz.so
// RUN: { %ksys --share %t/empty validate %t/root 2>&1; echo "exit $?"; } | %FileCheck %s --check-prefix=MISSING
// MISSING: ksys: error [P010E]: validation failed at linker scripts: lib/libz.so names libz-gone.so.1, which is not inside the root
// MISSING: exit 3
//
// RUN: rm %t/root/lib/libz.so && printf 'GROUP ( /opt/nowhere/libq-1.a )\n' > %t/root/lib/libq.a
// RUN: { python3 -c "import sys; sys.path.insert(0, sys.argv[1]); from release import package as p; from pathlib import Path; p.fix_ld_scripts(Path(sys.argv[2]))" %S/../../../Scripts %t/root; echo "exit $?"; } | %FileCheck %s --check-prefix=STOP
// STOP: [package] FAIL: root: linker scripts name files that are not in the root: lib/libq.a: /opt/nowhere/libq-1.a
// STOP: exit 1
