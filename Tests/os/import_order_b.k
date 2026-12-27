// RUN: %if sysroot-loongarch64-linux-musl %{ %kairo --type-check-only --target=loongarch64-linux-musl %S/import_order.k %}
// RUN: %if sysroot-powerpc-linux-musl %{ %kairo --type-check-only --target=powerpc-linux-musl %S/import_order.k %}
// RUN: %if sysroot-powerpc64-linux-musl %{ %kairo --type-check-only --target=powerpc64-linux-musl %S/import_order.k %}
// RUN: %if sysroot-powerpc64le-linux-musl %{ %kairo --type-check-only --target=powerpc64le-linux-musl %S/import_order.k %}
// RUN: %if sysroot-s390x-linux-musl %{ %kairo --type-check-only --target=s390x-linux-musl %S/import_order.k %}
// RUN: %if sysroot-mips-linux-musl %{ %kairo --type-check-only --target=mips-linux-musl %S/import_order.k %}
// RUN: %if sysroot-mipsel-linux-musl %{ %kairo --type-check-only --target=mipsel-linux-musl %S/import_order.k %}
// RUN: %if sysroot-mips64-linux-musl %{ %kairo --type-check-only --target=mips64-linux-musl %S/import_order.k %}
// RUN: %if sysroot-mips64el-linux-musl %{ %kairo --type-check-only --target=mips64el-linux-musl %S/import_order.k %}
// RUN: %if sysroot-x86_64-macosx %{ %kairo --type-check-only --target=x86_64-apple-macosx %S/import_order.k %}
// RUN: %if sysroot-arm64-macosx %{ %kairo --type-check-only --target=arm64-apple-macosx %S/import_order.k %}
//
// More targets of import_order.k, in a file of their own: a target builds its
// sysroot on first use, and one test for all of them outlasts the time limit
// on a slow host
//
