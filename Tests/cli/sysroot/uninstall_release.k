// Scripts/uninstall-release removes the trees install-release made, the links that lead into them,
// and the cache once no Kairo is left in the prefix. It leaves everything else: a tree the
// installer did not make, a link that leads elsewhere, a file of the user's beside them

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: shell
// RUN: rm -rf %t && mkdir -p %t/rel1 %t/rel2 %t/cache/kairo/lib %t/other/bin
// RUN: for v in 1.0.0 2.0.0; do n=kairo-$v-x86_64-linux-musl; mkdir -p %t/src/$n/bin; printf '#!/bin/sh\necho '$n'\n' > %t/src/$n/bin/kairo; cp %t/src/$n/bin/kairo %t/src/$n/bin/kcc; chmod +x %t/src/$n/bin/*; done
// RUN: cd %t/src && tar -cJf ../rel1/kairo-1.0.0-x86_64-linux-musl.tar.xz kairo-1.0.0-x86_64-linux-musl && tar -cJf ../rel2/kairo-2.0.0-x86_64-linux-musl.tar.xz kairo-2.0.0-x86_64-linux-musl
// RUN: for r in rel1 rel2; do cd %t/$r && { sha256sum *.tar.xz || shasum -a 256 *.tar.xz; } > SHA256SUMS; done
// RUN: env KAIRO_PREFIX=%t/p KAIRO_TRIPLE=x86_64-linux-musl KAIRO_BASE_URL=file://%t/rel1 sh %S/../../../Scripts/install-release
// RUN: env KAIRO_PREFIX=%t/p KAIRO_TRIPLE=x86_64-linux-musl KAIRO_BASE_URL=file://%t/rel2 sh %S/../../../Scripts/install-release
// RUN: touch %t/cache/kairo/lib/x %t/p/bin/mine %t/other/bin/tool && ln -s %t/other/bin/tool %t/p/bin/tool %if !system-windows %{ && ln -s %t/nowhere %t/p/bin/dangling %}
//
// One version: the other one keeps its links, and the cache stays
// RUN: env XDG_CACHE_HOME=%t/cache KAIRO_PREFIX=%t/p KAIRO_VERSION=1.0.0 sh %S/../../../Scripts/uninstall-release | %FileCheck %s --check-prefix=ONE
// ONE: removed {{.*}}/share/kairo/1.0.0
// ONE-NOT: links
// ONE: still in {{.*}}/share/kairo: 2.0.0 (so the cache stays)
// RUN: test ! -e %t/p/share/kairo/1.0.0 && test -e %t/cache/kairo/lib/x
// RUN: %t/p/bin/kairo | %FileCheck %s --check-prefix=RAN
// RAN: kairo-2.0.0
//
// Beside a tree of another name, only the installer's goes. The prefix is spelled another way here,
// and what a cut-off run left is cleared
// RUN: mkdir -p %t/p/share/kairo/dev/bin %t/p/share/kairo/.install-3.0.0.1 && touch %t/p/share/kairo/dev/bin/kairo && ln -s %t/p/share/kairo/dev/bin/kairo %t/p/bin/kairo-dev
// RUN: env XDG_CACHE_HOME=%t/cache KAIRO_PREFIX=%t/other/../p/ sh %S/../../../Scripts/uninstall-release | %FileCheck %s --check-prefixes=ALL%if !system-windows %{,LINKS%}
// ALL: removed {{.*}}/share/kairo/2.0.0
// Windows copies where ln -s is asked for, so there are no links to count there
// LINKS: removed 2 links from {{.*}}/bin
// ALL: still in {{.*}}/share/kairo: dev (so the cache stays)
// RUN: test ! -e %t/p/share/kairo/2.0.0 && test ! -e %t/p/share/kairo/.install-3.0.0.1 && test ! -L %t/p/bin/kairo && test ! -L %t/p/bin/kcc
// RUN: test -e %t/p/share/kairo/dev/bin/kairo && %if !system-windows %{ test -L %} %else %{ test -e %} %t/p/bin/kairo-dev && test -e %t/cache/kairo/lib/x
//
// The last one takes the cache and its own folder with it; the user's files stay
// RUN: rm -r %t/p/share/kairo/dev && env KAIRO_PREFIX=%t/p KAIRO_TRIPLE=x86_64-linux-musl KAIRO_BASE_URL=file://%t/rel2 sh %S/../../../Scripts/install-release
// RUN: env XDG_CACHE_HOME=%t/cache KAIRO_PREFIX=%t/p sh %S/../../../Scripts/uninstall-release | %FileCheck %s --check-prefix=LAST
// LAST: removed the cache {{.*}}/cache/kairo
// RUN: test ! -e %t/p/share/kairo && test ! -e %t/cache/kairo && test -d %t/cache
// RUN: test -e %t/p/bin/mine && %if !system-windows %{ test -L %} %else %{ test -e %} %t/p/bin/tool && test -e %t/other/bin/tool %if !system-windows %{ && test -L %t/p/bin/dangling %}
//
// Nothing to remove is an error, and it touches nothing
// RUN: mkdir -p %t/cache/kairo
// RUN: { env XDG_CACHE_HOME=%t/cache KAIRO_PREFIX=%t/p sh %S/../../../Scripts/uninstall-release && echo wrong; true; } | %FileCheck %s --check-prefix=NONE
// NONE: no Kairo from install.sh in {{.*}}/p/share/kairo
// NONE: set KAIRO_PREFIX to it
// NONE-NOT: wrong
// RUN: test -d %t/cache/kairo
