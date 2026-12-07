// glibc's crt1.o and Scrt1.o are joined from several objects by a relocatable
// link, which keeps each input's address-significance table but cannot point it
// at the merged symbol table (sh_link 0). With such a table, --icf=safe (every
// -O2 link) warns on each program linked against the start file, so the start
// files are compiled with none. --libc-only stops after the libc stages, so no
// runtimes are built.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: ksys, kcc, ksys-share, shell, host-linux
// RUN: rm -rf %t && mkdir -p %t/share/runtimes
// RUN: for e in %sysgen_share/*; do case "$(basename "$e")" in runtimes|registry.toml) ;; *) ln -s "$e" %t/share/ ;; esac; done
// RUN: %ksys --print-runtimes-revision > %t/share/runtimes/REVISION
// RUN: python3 -c "import sys; sys.path.insert(0, sys.argv[1]); import ksys_env; print(ksys_env.tree_sha256(sys.argv[2]))" %S/inputs %t/share/runtimes > %t/rt.sha
// RUN: sed "s/^\"runtimes\"  *= \"[0-9a-f]*\"/\"runtimes\" = \"$(cat %t/rt.sha)\"/" %sysgen_share/registry.toml > %t/share/registry.toml
// RUN: env KAIRO_SYSROOT_CACHE=%t/cache %ksys --share %t/share build x86_64-linux-gnu-glibc2.31 --libc-only --out %t/x86 > %t/build.log 2>&1
// RUN: cd %t/x86/lib && "$(dirname %ksys)/llvm-objdump" -h crt1.o Scrt1.o | %FileCheck %s
// CHECK: crt1.o:
// CHECK-NOT: llvm_addrsig
// CHECK: Scrt1.o:
// CHECK-NOT: llvm_addrsig
// RUN: rm -rf %t/cache %t/x86
