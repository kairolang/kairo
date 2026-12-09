// sys::start's check of descriptors 0 to 2 is one fcntl each and opens
// nothing when all three are open; a closed one costs one open of
// /dev/null, which takes its number.

// REQUIRES: host-linux, strace, shell
// RUN: rm -rf %t && mkdir -p %t/d
// RUN: python3 %S/../../../Scripts/sys_gen.py gen --out %t/sys
// RUN: %kairo --sys-dir %t/sys %S/../lib_start_std_fds_run.k -o %t/exe
// RUN: env SYS_TEST_DIR=%t/d strace -qq -e trace=fcntl,openat,open -o %t/all %t/exe >/dev/null
// RUN: %FileCheck --check-prefix=ALL %s < %t/all
// RUN: env SYS_TEST_DIR=%t/d strace -qq -e trace=fcntl,openat,open -o %t/one %t/exe >&-
// RUN: %FileCheck --check-prefix=ONE %s < %t/one
// ALL: fcntl(0, F_GETFD)
// ALL-NEXT: fcntl(1, F_GETFD)
// ALL-NEXT: fcntl(2, F_GETFD)
// ALL-NOT: /dev/null
// ONE: fcntl(0, F_GETFD)
// ONE-NEXT: fcntl(1, F_GETFD) = -1 EBADF
// ONE-NEXT: openat(AT_FDCWD, "/dev/null", O_RDWR) = 1
// ONE-NEXT: fcntl(2, F_GETFD)
// ONE-NOT: /dev/null
