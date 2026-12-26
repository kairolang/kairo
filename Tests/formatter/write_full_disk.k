// RUN: rm -rf %t.d && mkdir -p %t.d/full %t.d/src
// RUN: awk 'BEGIN { for (i = 0; i < 300; i++) print "fn go" i "()   {a();b();c()}" }' > %t.d/old.k
// RUN: %kfmt --stdout %t.d/old.k > %t.d/new.k
// RUN: unshare -rm sh -c 'cd %t.d && mount -t tmpfs -o size=32k t full && cp old.k full/a.k && { cat /dev/zero > full/filler 2>/dev/null; %kfmt --write full/a.k 2>&1; echo "exit=$?"; cmp full/a.k old.k && echo kept; ls full; }' | %FileCheck %s
// RUN: unshare -rm sh -c 'cd %t.d && mount -t tmpfs -o size=32k t full && cp old.k full/a.k && { cat /dev/zero > full/filler 2>/dev/null; : > src/b.k; mount --bind full/a.k src/b.k; %kfmt --write src/b.k 2>&1; echo "exit=$?"; }' | %FileCheck %s --check-prefix=MOUNT
// RUN: cmp %t.d/src/b.k.tmp-*.tmp %t.d/new.k
// REQUIRES: shell, host-linux
//
// A full disk leaves the source as it was, says why, and leaves no temporary.
// A file that is a mount point cannot be renamed over, so it is written in
// place: when that write fails, the message names the temporary that holds
// the whole new text.

// CHECK: a.k: cannot write: No space left on device
// CHECK: exit=1
// CHECK: kept
// CHECK-NOT: tmp-
// CHECK: filler
// MOUNT: b.k: cannot write: No space left on device; the whole new text is in {{.*}}b.k.tmp-{{.*}}.tmp
// MOUNT: exit=1
