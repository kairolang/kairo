// Scripts/smoke_release.py's header check: an unpacked archive whose kairo is
// built for another architecture than the triple in the tree's name fails before
// anything runs, so does an x86_64 program with no FreeBSD note in a FreeBSD
// archive, and a tree whose programs match passes.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t && mkdir -p %t
// RUN: python3 -c "import sys,os;d=sys.argv[1];m=int(sys.argv[2]);os.makedirs(d+'/bin',exist_ok=True);[open(d+'/bin/'+t,'wb').write(bytes([127,69,76,70,2,1,1])+bytes(11)+(m if t=='kairo' else 62).to_bytes(2,'little')) for t in ('kairo','kcc','kld')]" %t/kairo-0.0.0-x86_64-linux-musl 183
// RUN: python3 -c "import sys,os;d=sys.argv[1];m=int(sys.argv[2]);os.makedirs(d+'/bin',exist_ok=True);[open(d+'/bin/'+t,'wb').write(bytes([127,69,76,70,2,1,1])+bytes(11)+(m if t=='kairo' else 62).to_bytes(2,'little')) for t in ('kairo','kcc','kld')]" %t/good/kairo-0.0.0-x86_64-linux-musl 62
// RUN: python3 -c "import sys,os;d=sys.argv[1];m=int(sys.argv[2]);os.makedirs(d+'/bin',exist_ok=True);[open(d+'/bin/'+t,'wb').write(bytes([127,69,76,70,2,1,1])+bytes(11)+(m if t=='kairo' else 62).to_bytes(2,'little')) for t in ('kairo','kcc','kld')]" %t/kairo-0.0.0-x86_64-unknown-freebsd 62
// RUN: { python3 %S/../../../Scripts/smoke_release.py %t/kairo-0.0.0-x86_64-linux-musl --tier archive --no-run --scratch %t/s1; echo "exit $?"; } | %FileCheck %s --check-prefix=ARCH
// RUN: { python3 %S/../../../Scripts/smoke_release.py %t/kairo-0.0.0-x86_64-unknown-freebsd --tier archive --no-run --scratch %t/s2; echo "exit $?"; } | %FileCheck %s --check-prefix=OS
// RUN: { python3 %S/../../../Scripts/smoke_release.py %t/good/kairo-0.0.0-x86_64-linux-musl --tier archive --no-run --scratch %t/s3; echo "exit $?"; } | %FileCheck %s --check-prefix=GOOD
// ARCH:      FAIL  header check of bin/ for x86_64-linux-musl  (want ('ELF', 62, 2, ''); kairo: ('ELF', 183, 2, ''))
// ARCH-NEXT: SKIP  kairo --version
// ARCH:      exit 1
// OS:        FAIL  header check of bin/ for x86_64-unknown-freebsd  (want ('ELF', 62, 2, 'FreeBSD'); kairo: ('ELF', 62, 2, '')
// OS:        exit 1
// GOOD:      PASS  header check of bin/ for x86_64-linux-musl  (3 executables are ELF for x86_64)
// GOOD:      exit 0
