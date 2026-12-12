/* Checks fdt_hz.h on crafted device trees: the rate of a sound tree, and 0
 * for every way a blob can be wrong. Each blob sits in a heap block of its
 * exact size, so a read past it is a fault under a sanitizer. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "fdt_hz.h"

struct blob {
    unsigned char st[256];
    size_t        sn;
    char          strs[128];
    size_t        tn;
};

static void put32(unsigned char *p, uint32_t v) {
    p[0] = v >> 24;
    p[1] = v >> 16;
    p[2] = v >> 8;
    p[3] = (unsigned char)v;
}
static void tok(struct blob *b, uint32_t t) {
    put32(b->st + b->sn, t);
    b->sn += 4;
}
static void begin(struct blob *b, const char *name) {
    tok(b, 1);
    size_t n = strlen(name) + 1;
    memcpy(b->st + b->sn, name, n);
    b->sn += (n + 3) & ~(size_t)3;
}
static void end(struct blob *b) { tok(b, 2); }
/* a property whose value is `n` bytes of `v`, zero padded to a word */
static void prop(struct blob *b, const char *name, const unsigned char *v, uint32_t n) {
    size_t off = b->tn;
    memcpy(b->strs + b->tn, name, strlen(name) + 1);
    b->tn += strlen(name) + 1;
    tok(b, 3);
    put32(b->st + b->sn, n);
    put32(b->st + b->sn + 4, (uint32_t)off);
    b->sn += 8;
    memcpy(b->st + b->sn, v, n);
    b->sn += (n + 3) & ~(size_t)3;
}
static void prop32(struct blob *b, const char *name, uint32_t v) {
    unsigned char w[4];
    put32(w, v);
    prop(b, name, w, 4);
}

/* the header over the blocks, then the blob in a block of exactly its size */
static unsigned char *seal(const struct blob *b, uint32_t version, uint32_t total_adj, size_t *len) {
    size_t         so = 40, to = so + b->sn, total = to + b->tn;
    unsigned char *h = (unsigned char *)malloc(total);
    memset(h, 0, total);
    put32(h, OS_FDT_MAGIC);
    put32(h + 4, (uint32_t)total + total_adj);
    put32(h + 8, (uint32_t)so);
    put32(h + 12, (uint32_t)to);
    put32(h + 20, version);
    put32(h + 24, 16);
    put32(h + 32, (uint32_t)b->tn);
    put32(h + 36, (uint32_t)b->sn);
    memcpy(h + so, b->st, b->sn);
    memcpy(h + to, b->strs, b->tn);
    *len = total;
    return h;
}

static int failed;
static void expect(const char *what, const void *fdt, uint64_t want) {
    uint64_t got = os_fdt_timebase_hz(fdt);
    if (got != want) {
        printf("FAIL %s: got %llu, want %llu\n", what, (unsigned long long)got, (unsigned long long)want);
        failed = 1;
    }
}

/* /  { #address-cells; cpus { timebase-frequency = <hz>; cpu@0 { } } } */
static void tree(struct blob *b, uint32_t hz_len, const char *cpus_name, int under_root) {
    memset(b, 0, sizeof *b);
    begin(b, "");
    prop32(b, "#address-cells", 2);
    if (under_root) {
        prop32(b, "timebase-frequency", 123);
    }
    begin(b, cpus_name);
    if (!under_root && hz_len == 4) {
        prop32(b, "timebase-frequency", 10000000);
    } else if (!under_root && hz_len == 8) {
        unsigned char v[8] = {0, 0, 0, 1, 0, 0, 0, 5};
        prop(b, "timebase-frequency", v, 8);
    } else if (!under_root) {
        unsigned char v[3] = {1, 2, 3};
        prop(b, "timebase-frequency", v, hz_len);
    }
    begin(b, "cpu@0");
    end(b);
    end(b);
    end(b);
    tok(b, 9);
}

int main(void) {
    struct blob    b;
    size_t         n;
    unsigned char *h;

    tree(&b, 4, "cpus", 0);
    h = seal(&b, 17, 0, &n);
    expect("one cell", h, 10000000);
    /* the same bytes, but the blob claims to end early / late / not 17 */
    put32(h + 4, (uint32_t)n - 1);
    expect("strings run past totalsize", h, 0);
    put32(h + 4, (uint32_t)n);
    put32(h + 20, 16);
    expect("version 16 has no struct size", h, 0);
    put32(h + 20, 17);
    put32(h + 24, 18);
    expect("needs a newer reader", h, 0);
    put32(h + 24, 16);
    put32(h + 8, 42);
    expect("unaligned struct block", h, 0);
    put32(h + 8, 40);
    put32(h + 8, 0xFFFFFFF8u);
    expect("struct block outside", h, 0);
    put32(h + 8, 40);
    put32(h + 36, (uint32_t)n);
    expect("struct size past totalsize", h, 0);
    put32(h + 36, (uint32_t)b.sn);
    put32(h + 12, 0xFFFFFFFFu);
    expect("strings block outside", h, 0);
    put32(h + 12, (uint32_t)(40 + b.sn));
    put32(h + 32, (uint32_t)n);
    expect("strings size past totalsize", h, 0);
    put32(h + 32, (uint32_t)b.tn);
    expect("restored", h, 10000000);
    h[0] ^= 1;
    expect("magic", h, 0);
    free(h);
    expect("null", 0, 0);

    tree(&b, 8, "cpus", 0);
    h = seal(&b, 17, 0, &n);
    expect("two cells", h, 0x100000005ull);
    free(h);

    tree(&b, 3, "cpus", 0);
    h = seal(&b, 17, 0, &n);
    expect("a 3-byte value", h, 0);
    free(h);

    tree(&b, 4, "cpus-extra", 0);
    h = seal(&b, 17, 0, &n);
    expect("another node's name", h, 0);
    free(h);

    tree(&b, 4, "cpus", 1);
    h = seal(&b, 17, 0, &n);
    expect("rate at the root, none in /cpus", h, 0);
    free(h);

    /* a property cut short: the blob ends inside its value */
    tree(&b, 4, "cpus", 0);
    {
        struct blob c = b;
        /* root (8), #address-cells (16), cpus (12), the timebase's token and
         * header (12), then 2 bytes of its 4-byte value */
        c.sn = 8 + 16 + 12 + 12 + 2;
        h    = seal(&c, 17, 0, &n);
        expect("value past the struct block", h, 0);
        free(h);
    }

    /* the block ends inside cpus: the rate came first */
    tree(&b, 4, "cpus", 0);
    b.sn -= 4 * 4;
    h = seal(&b, 17, 0, &n);
    expect("rate found before the block ends", h, 10000000);
    free(h);

    /* a name offset outside the strings block */
    tree(&b, 4, "cpus", 0);
    h = seal(&b, 17, 0, &n);
    {
        size_t at = 40;
        /* the first property of the root: token, len, nameoff */
        at += 4 + 4;
        put32(h + at + 4 + 4, 0x1000);
        expect("name offset outside strings", h, 0);
    }
    free(h);

    /* a name with no terminator inside the strings block */
    tree(&b, 4, "cpus", 0);
    {
        memset(b.strs, 'x', sizeof b.strs);
        b.tn = sizeof b.strs;
    }
    h = seal(&b, 17, 0, &n);
    expect("unterminated names", h, 0);
    free(h);

    /* a node name with no terminator inside the struct block */
    memset(&b, 0, sizeof b);
    tok(&b, 1);
    memset(b.st + b.sn, 'a', 8);
    b.sn += 8;
    h = seal(&b, 17, 0, &n);
    expect("unterminated node name", h, 0);
    free(h);

    /* a token that is not one */
    memset(&b, 0, sizeof b);
    begin(&b, "");
    tok(&b, 77);
    h = seal(&b, 17, 0, &n);
    expect("bad token", h, 0);
    free(h);

    if (!failed) {
        puts("fdt ok");
    }
    return failed;
}
