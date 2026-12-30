// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: printf 'fn a() {\n}\n' > %t.d/in.k && %kfmt --stdout %t.d/in.k > %t.d/a.k && rm %t.d/in.k
// RUN: touch -t 200101010000 %t.d/a.k && ls -li %t.d/a.k > %t.before
// RUN: %kfmt --write %t.d/a.k
// RUN: ls -li %t.d/a.k > %t.after && cmp %t.before %t.after
// REQUIRES: shell
// UNSUPPORTED: system-windows
//
// A file that is already formatted is not written: the same file, with the
// same times.
