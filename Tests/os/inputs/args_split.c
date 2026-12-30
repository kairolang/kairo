/* Checks args.h on the host: the Shell's and GRUB's rules, UTF-16, LoadOptions
 * that is not text, device paths, Multiboot2 information, device trees and
 * the table's limits. */
#include <stdio.h>
#include <string.h>

#include "args.h"

static struct os_args a;
static int            failed;

static void reset(void) { memset(&a, 0, sizeof a); }

/* the table's words as <a><b>, and argv's null behind them */
static void expect(const char *what, const char *want) {
    static char got[8192];
    size_t      n = 0;
    got[0]        = 0;
    for (int i = 0; i < a.count; ++i) {
        n += (size_t)snprintf(got + n, sizeof got - n, "<%s>", a.argv[i]);
    }
    if (strcmp(got, want) || a.argv[a.count]) {
        printf("FAIL %s: got %s, want %s\n", what, got, want);
        failed = 1;
    }
}

static void line(const char *what, enum os_args_rule rule, const char *text, const char *want) {
    reset();
    os_args_split(&a, text, (size_t)-1, 0, rule);
    expect(what, want);
}

/* UTF-16 units, little-endian, as LoadOptions holds them */
static const unsigned char *units(const uint16_t *u, size_t n) {
    static unsigned char b[256];
    for (size_t i = 0; i < n; ++i) {
        b[2 * i]     = (unsigned char)u[i];
        b[2 * i + 1] = (unsigned char)(u[i] >> 8);
    }
    return b;
}

static void text(const char *what, const uint16_t *u, size_t n, size_t bytes, size_t want) {
    size_t got = os_args_text(u ? units(u, n) : 0, bytes);
    if (got != want) {
        printf("FAIL %s: %u units, want %u\n", what, (unsigned)got, (unsigned)want);
        failed = 1;
    }
}

/* a file path node holding the ASCII \`s\` */
static size_t node(unsigned char *p, int type, const char *s) {
    size_t len = 4 + 2 * (strlen(s) + 1);
    memset(p, 0, len);
    p[0] = (unsigned char)type;
    p[1] = 4;
    p[2] = (unsigned char)len;
    for (size_t i = 0; s[i]; ++i) {
        p[4 + 2 * i] = (unsigned char)s[i];
    }
    return len;
}

/* Multiboot2 information: the size, then the tags of \`line\` and \`loader\` */
static _Alignas(8) unsigned char info[512];

static size_t tag(size_t at, uint32_t type, const char *s) {
    uint32_t size = (uint32_t)(8 + strlen(s) + 1);
    memcpy(info + at, &type, 4);
    memcpy(info + at + 4, &size, 4);
    memcpy(info + at + 8, s, size - 8);
    return at + ((size + 7) & ~7u);
}

static void multiboot(const char *what, const char *cmdline, const char *loader, const char *want) {
    memset(info, 0, sizeof info);
    size_t at = 8;
    if (cmdline) {
        at = tag(at, 1, cmdline);
    }
    if (loader) {
        at = tag(at, 2, loader);
    }
    uint32_t total = (uint32_t)at + 8, size = 8;
    memcpy(info, &total, 4);
    memcpy(info + at + 4, &size, 4);
    reset();
    os_args_multiboot(&a, 0x36D76289, (uintptr_t)info);
    expect(what, want);
}

/* a device tree: / { <name> { bootargs = <value>; }; }, or with \`deep\` the
 * node one level further down */
static unsigned char tree[512];

static void put32(size_t at, uint32_t v) {
    tree[at]     = (unsigned char)(v >> 24);
    tree[at + 1] = (unsigned char)(v >> 16);
    tree[at + 2] = (unsigned char)(v >> 8);
    tree[at + 3] = (unsigned char)v;
}

static void device_tree(const char *what, const char *name, int deep, const char *value, const char *want) {
    memset(tree, 0, sizeof tree);
    size_t   at  = 40;
    uint32_t len = (uint32_t)strlen(value) + 1;
    put32(at, 1); /* the root, its name empty */
    at += 8;
    if (deep) {
        put32(at, 1);
        memcpy(tree + at + 4, "soc", 4);
        at += 8;
    }
    put32(at, 1);
    memcpy(tree + at + 4, name, strlen(name) + 1);
    at += 4 + ((strlen(name) + 4) & ~(size_t)3);
    put32(at, 3);
    put32(at + 4, len);
    put32(at + 8, 0);
    memcpy(tree + at + 12, value, len);
    at += 12 + ((len + 3) & ~3u);
    for (int i = 0; i < 2 + deep; ++i, at += 4) {
        put32(at, 2);
    }
    put32(at, 9);
    at += 4;
    size_t strings = at;
    memcpy(tree + strings, "bootargs", 9);
    put32(0, OS_FDT_MAGIC);
    put32(4, (uint32_t)strings + 9);
    put32(8, 40);
    put32(12, (uint32_t)strings);
    put32(20, 17);
    put32(24, 16);
    put32(32, 9);
    put32(36, (uint32_t)strings - 40);
    reset();
    os_args_fdt(&a, tree);
    expect(what, want);
}

int main(void) {
    line("shell", OS_ARGS_SHELL, "one \"two three\" \"\" a^\"b ^^x \"q ^\"r\" ^",
         "<one><two three><><a\"b><^x><q \"r>");
    line("shell others", OS_ARGS_SHELL, "'a b' c\\d a\"b c\"d\tx\ny \"open end",
         "<'a><b'><c\\d><ab cd><x><y><open end>");
    line("shell blanks", OS_ARGS_SHELL, "  \t  ", "");
    line("grub", OS_ARGS_GRUB, "'q \\\"x' a\\ b \"c\\\"d\" 'it''s' $x ^y \\\\ \"\"",
         "<q \\\"x><a b><c\"d><its><$x><^y><\\><>");
    line("grub ends", OS_ARGS_GRUB, " 'a b\\' c\\", "<a b\\><c>");
    line("whole", OS_ARGS_WHOLE, "two words \"q\" ^ \\", "<two words \"q\" ^ \\>");
    line("whole empty", OS_ARGS_WHOLE, "", "<>");

    /* é, a pair, a lone high before a letter, a lone low, a high at the end */
    static const uint16_t w[] = {0xE9, ' ', 0xD83D, 0xDE00, ' ', 0xD800, 'b', ' ', 0xDC00, ' ', 0xFFFF, 0xD800};
    reset();
    os_args_split(&a, units(w, 12), 12, 1, OS_ARGS_SHELL);
    expect("utf-16", "<\xc3\xa9><\xf0\x9f\x98\x80><\xed\xa0\x80" "b><\xed\xb0\x80><\xef\xbf\xbf\xed\xa0\x80>");

    static const uint16_t plain[] = {'a', '\t', 'b', 0, 1, 1};
    static const uint16_t lined[] = {'a', '\r', '\n', 0};
    static const uint16_t two[]   = {'a', '\n', 'b', 0};
    static const uint16_t blob[]  = {1, 0, 'a', 0};
    static const uint16_t bell[]  = {'a', 7, 0};
    text("to the terminator", plain, 6, 12, 3);
    text("no terminator", plain, 6, 4, 2);
    text("odd size", plain, 6, 5, 0);
    text("size 0", plain, 6, 0, 0);
    text("empty", plain + 3, 1, 2, 0);
    text("null", 0, 0, 8, 0);
    text("line end", lined, 4, 8, 3);
    text("two lines", two, 4, 8, 0);
    text("binary", blob, 4, 8, 0);
    text("control", bell, 3, 6, 0);

    static unsigned char path[256];
    size_t               n = node(path, 4, "\\EFI\\BOOT");
    n += node(path + n, 1, "not a file");
    n += node(path + n, 4, "a\\");
    n += node(path + n, 4, "x.efi");
    path[n]     = 0x7F;
    path[n + 1] = 0xFF;
    path[n + 2] = 4;
    reset();
    os_args_path(&a, path);
    expect("path", "<\\EFI\\BOOT\\a\\x.efi>");
    path[2] = 2; /* a node shorter than its header */
    reset();
    os_args_path(&a, path);
    expect("broken path", "<>");
    reset();
    os_args_path(&a, 0);
    expect("no path", "<>");

    multiboot("grub's", "a 'b c' \\\\", "GRUB 2.12", "<><a><b c><\\>");
    multiboot("qemu's", "/a\\b/k.elf x", "qemu", "</a\\b/k.elf><x>");
    multiboot("qemu's alone", "/k.elf ", "qemu", "</k.elf>");
    multiboot("iPXE's", "http://h/k.elf y", "iPXE 1.21", "<http://h/k.elf><y>");
    multiboot("another name", "x y", "qemux", "<><x><y>");
    multiboot("no name", "x y", 0, "<><x><y>");
    multiboot("no line", 0, "GRUB 2.12", "<>");
    multiboot("a tag past the end", "x", 0, "<><x>");
    uint32_t short_total = 16;
    memcpy(info, &short_total, 4);
    reset();
    os_args_multiboot(&a, 0x36D76289, (uintptr_t)info);
    expect("cut short", "<>");
    reset();
    os_args_multiboot(&a, 0x12345678, (uintptr_t)info);
    expect("another magic", "");

    device_tree("bootargs", "chosen", 0, "a \"b c\" d\\ e", "<><a><b c><d e>");
    device_tree("another node", "memory", 0, "a", "<>");
    device_tree("deeper", "chosen", 1, "a", "<>");
    reset();
    os_args_fdt(&a, 0);
    expect("no tree", "<>");

    static char long_text[OS_ARGS_TEXT + 8];
    memset(long_text, 'w', sizeof long_text - 1);
    reset();
    os_args_split(&a, "", 0, 0, OS_ARGS_WHOLE);
    os_args_split(&a, long_text, OS_ARGS_TEXT - 2, 0, OS_ARGS_GRUB);
    os_args_split(&a, "x", 1, 0, OS_ARGS_GRUB);
    if (a.count != 2 || strlen(a.argv[1]) != OS_ARGS_TEXT - 2 || a.argv[2]) {
        puts("FAIL a word that fills the table");
        failed = 1;
    }
    reset();
    os_args_split(&a, "a", 1, 0, OS_ARGS_GRUB);
    os_args_split(&a, long_text, (size_t)-1, 0, OS_ARGS_GRUB);
    os_args_split(&a, "x", 1, 0, OS_ARGS_GRUB);
    expect("a word too long, and all after it", "<a>");
    reset();
    for (int i = 0; i < OS_ARGS_MAX + 3; ++i) {
        os_args_split(&a, "w", 1, 0, OS_ARGS_GRUB);
    }
    if (a.count != OS_ARGS_MAX || a.argv[OS_ARGS_MAX]) {
        puts("FAIL too many words");
        failed = 1;
    }

    if (!failed) {
        puts("args ok");
    }
    return failed;
}
