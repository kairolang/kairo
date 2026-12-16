// The directory a -c run spills the library's, the runtime's and an unnamed
// import's objects to is made in the temp directory and removed when the run
// ends. One a killed run left is removed by the next -c run once it is a day
// old, and a younger one is not touched.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot, host-linux
// RUN: rm -rf %t.d && mkdir -p %t.d/tmp %t.d/cwd
// RUN: mkdir %t.d/tmp/kairo-obj-old %t.d/tmp/kairo-obj-new && touch %t.d/tmp/kairo-obj-old/left.o && touch -d '3 days ago' %t.d/tmp/kairo-obj-old
// RUN: cd %t.d/cwd && env TMPDIR=%t.d/tmp %kairo -c %S/inputs/compile_only_named/main.k -I %S/inputs/compile_only_named -o %t.d/main.o
// RUN: test -s %t.d/main.o
// RUN: test ! -e %t.d/tmp/kairo-obj-old
// RUN: test -z "$(find %t.d/tmp -mindepth 1 ! -name kairo-obj-new)"
// RUN: test -z "$(find %t.d/cwd -mindepth 1)"
