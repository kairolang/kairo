// A glibc stub DSO is a link-time stand-in (Compiler/Spec/SysRoot.md 4.6), and
// running one must say so: the stub ld.so, run directly or as the interpreter of
// a program linked against the root, prints that it is a link-only stand-in and
// how to run the program, then exits 127. With no entry point the kernel jumps
// to the DSO's address 0 and the process dies of SIGSEGV. The entry symbol is
// hidden, so the versioned dynsym a link reads is unchanged.
// --libc-only stops after the libc stages, so no runtimes are built.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: ksys, kcc, ksys-share, shell, host-linux, host-x86_64
// RUN: rm -rf %t && mkdir -p %t/share/runtimes
// RUN: for e in %sysgen_share/*; do case "$(basename "$e")" in runtimes|registry.toml) ;; *) ln -s "$e" %t/share/ ;; esac; done
// RUN: %ksys --print-runtimes-revision > %t/share/runtimes/REVISION
// RUN: python3 -c "import sys; sys.path.insert(0, sys.argv[1]); import ksys_env; print(ksys_env.tree_sha256(sys.argv[2]))" %S/inputs %t/share/runtimes > %t/rt.sha
// RUN: sed "s/^\"runtimes\"  *= \"[0-9a-f]*\"/\"runtimes\" = \"$(cat %t/rt.sha)\"/" %sysgen_share/registry.toml > %t/share/registry.toml
// RUN: env KAIRO_SYSROOT_CACHE=%t/cache %ksys --share %t/share build x86_64-linux-gnu-glibc2.31 --libc-only --out %t/x86 > %t/build.log 2>&1
//
// RUN: { %t/x86/lib/ld-2.31.so 2>&1; echo "exit $?"; } | %FileCheck %s --check-prefix=LD
// LD: ld-linux-x86-64.so.2: a link-only glibc stand-in built by ksys; it cannot run programs.
// LD-NEXT: Run the program against the real glibc of the target: on the target machine, or with qemu-x86_64 -L <a real glibc root>.
// LD-NEXT: exit 127
//
// RUN: { %t/x86/lib/libc-2.31.so 2>&1; echo "exit $?"; } | %FileCheck %s --check-prefix=LIBC
// LIBC: libc.so.6: a link-only glibc stand-in built by ksys; it cannot run programs.
// LIBC: exit 127
//
// RUN: "$(dirname %ksys)/llvm-nm" -D %t/x86/lib/libc-2.31.so | %FileCheck %s --check-prefix=SYM
// SYM-NOT: __kairo_stub
// SYM: {{ }}memcpy@@GLIBC_2.14{{$}}
// SYM-NOT: __kairo_stub
//
// RUN: "$(dirname %ksys)/llvm-nm" -D %t/x86/lib/ld-2.31.so | %FileCheck %s --check-prefix=LDSYM
// LDSYM-NOT: __kairo_stub
// LDSYM: {{ }}__libc_stack_end@@GLIBC_2.2.5{{$}}
// LDSYM-NOT: __kairo_stub
//
// RUN: rm -rf %t/cache %t/x86
