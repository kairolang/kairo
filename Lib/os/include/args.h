/* --- The Kairo Project ------------------------- Lib/os/include/args.h --- *
 *
 *   The arguments of a program on a target with no OS. The start code fills
 *   one table (nolibc_rt.c's) before any program code runs, and before the
 *   loader's memory may be reused; main's argv and sys::args read it.
 *   Argument 0 is the program's name: where the loader gives none it is the
 *   image's path on UEFI and an empty text elsewhere.
 *
 *     UEFI Shell      EFI_SHELL_PARAMETERS_PROTOCOL's arguments, already split
 *     UEFI otherwise  LoadedImage's LoadOptions, UTF-16, split by the Shell's
 *                     rule; data that is not text gives no arguments
 *     x86, no OS      the Multiboot or Multiboot2 command line, split by
 *                     GRUB's rule; none without one (16-bit code, a flat
 *                     image started by something else)
 *     virt boards     the device tree's /chosen/bootargs, GRUB's rule
 *
 *   The Shell's rule (UEFI Shell 2.2, 3.4, as edk2's Shell
 *   splits): blanks separate words, "..." keeps blanks in a word and may be
 *   empty, ^ takes the next character as it is, inside quotes too. The Shell
 *   refuses a quote with no end; here it runs to the end of the text.
 *
 *   GRUB's rule, the reverse of how it writes a command line
 *   (grub_create_loader_cmdline: a backslash before each backslash and
 *   quote, "..." around a word with a space): blanks separate words, a
 *   backslash takes the next character as it is, '...' takes everything as
 *   it is, "..." keeps blanks and still reads backslashes. $ is itself.
 *
 *   The table holds OS_ARGS_TEXT bytes and OS_ARGS_MAX arguments. The first
 *   word that does not fit and every word after it are left out: no word is
 *   ever cut.
 *
 *   Header-only and C or C++, but for the table and its two readers.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------- */

#ifndef KAIRO_OS_ARGS_H
#define KAIRO_OS_ARGS_H

#include <stddef.h>
#include <stdint.h>

#include "fdt.h"

#if defined(__kairo_env_code16__)
/* 16-bit code has no command line to read, and its data shares 64 KiB */
#define OS_ARGS_TEXT 1
#define OS_ARGS_MAX  1
#else
#define OS_ARGS_TEXT 4096
#define OS_ARGS_MAX  256
#endif

enum os_args_rule { OS_ARGS_WHOLE, OS_ARGS_SHELL, OS_ARGS_GRUB };

struct os_args {
    int    count;                 /* 0 until the start code filled it */
    int    full;                  /* a word did not fit */
    size_t used;                  /* bytes of text taken */
    char  *argv[OS_ARGS_MAX + 1]; /* count words, then null */
    char   text[OS_ARGS_TEXT];
};

#ifdef __cplusplus
extern "C" {
#endif
/* nolibc_rt.c, read by os::arch::args. Before the table is filled, argument 0
 * alone, empty */
extern struct os_args os_args_table;
int    os_args_count(void);
char **os_args_vector(void);
#ifdef __cplusplus
}
#endif

/* bytes, or little-endian UTF-16 units that may be unaligned */
struct os_args_src {
    const unsigned char *p;
    size_t               n, i; /* in units */
    int                  wide;
};

/* the next byte or code point, 0 from the text's end or terminator on. an
 * unpaired surrogate is itself */
static inline uint32_t os_args_next(struct os_args_src *s) {
    if (s->i >= s->n) {
        return 0;
    }
    uint32_t c = s->wide ? (uint32_t)(s->p[2 * s->i] | s->p[2 * s->i + 1] << 8) : s->p[s->i];
    if (!c) {
        return 0;
    }
    ++s->i;
    if (s->wide && c >= 0xD800 && c < 0xDC00 && s->i < s->n) {
        uint32_t lo = (uint32_t)(s->p[2 * s->i] | s->p[2 * s->i + 1] << 8);
        if (lo >= 0xDC00 && lo < 0xE000) {
            ++s->i;
            c = 0x10000 + ((c - 0xD800) << 10) + (lo - 0xDC00);
        }
    }
    return c;
}

/* one byte of the word being built, room for its terminator kept */
static inline void os_args_byte(struct os_args *a, uint32_t b) {
    if (a->full || a->used + 1 >= OS_ARGS_TEXT) {
        a->full = 1;
        return;
    }
    a->text[a->used++] = (char)b;
}

/* a byte as it is, a code point as WTF-8 (sys::os_str's form) */
static inline void os_args_put(struct os_args *a, uint32_t c, int wide) {
    if (!wide || c < 0x80) {
        os_args_byte(a, c);
        return;
    }
    int      more = c < 0x800 ? 1 : c < 0x10000 ? 2 : 3;
    uint32_t lead = more == 1 ? 0xC0 : more == 2 ? 0xE0 : 0xF0;
    os_args_byte(a, lead | c >> (6 * more));
    while (more--) {
        os_args_byte(a, 0x80 | (c >> (6 * more) & 0x3F));
    }
}

/* the word that starts at text[at] is whole: it joins argv, unless it or
 * one before it did not fit */
static inline void os_args_end(struct os_args *a, size_t at) {
    if (a->full || a->count >= OS_ARGS_MAX || a->used >= OS_ARGS_TEXT) {
        a->full = 1;
        a->used = at;
        return;
    }
    a->text[a->used++]  = 0;
    a->argv[a->count++] = a->text + at;
    a->argv[a->count]   = 0;
}

/* Appends the words of the `n` units at `src`, which end at a terminator
 * before that. OS_ARGS_WHOLE: all of it is one word, empty or not. */
static inline void os_args_split(struct os_args *a, const void *src, size_t n, int wide, enum os_args_rule rule) {
    struct os_args_src s     = {(const unsigned char *)src, n, 0, wide};
    uint32_t           esc   = rule == OS_ARGS_SHELL ? '^' : rule == OS_ARGS_GRUB ? '\\' : 0;
    uint32_t           quote = 0;
    size_t             at    = a->used;
    int                word  = rule == OS_ARGS_WHOLE;
    for (;;) {
        uint32_t c = os_args_next(&s);
        if (c && c == esc && quote != '\'') {
            c = os_args_next(&s);
            if (c) {
                os_args_put(a, c, wide);
                word = 1;
            }
            continue;
        }
        if (rule != OS_ARGS_WHOLE && (c == '"' || (c == '\'' && rule == OS_ARGS_GRUB)) && (!quote || quote == c)) {
            quote = quote ? 0 : c;
            word  = 1; /* "" is a word */
            continue;
        }
        if (!c || (rule != OS_ARGS_WHOLE && !quote && (c == ' ' || (c >= '\t' && c <= '\r')))) {
            if (word) {
                os_args_end(a, at);
            }
            if (!c) {
                return;
            }
            at   = a->used;
            word = 0;
            continue;
        }
        os_args_put(a, c, wide);
        word = 1;
    }
}

/* --- UEFI ---------------------------------------------------------------- */

/* How many UTF-16 units of the `bytes` at `p` are a command line, up to its
 * terminator; 0 for anything else. LoadOptions is whatever the loader put
 * there, firmware's own boot entries hold binary data: text has an even
 * size and no control character but tabs, and line ends at its end. */
static inline size_t os_args_text(const void *p, size_t bytes) {
    const unsigned char *b     = (const unsigned char *)p;
    int                  ended = 0;
    size_t               n     = 0;
    if (!b || bytes % 2) {
        return 0;
    }
    for (; n < bytes / 2; ++n) {
        uint32_t c = (uint32_t)(b[2 * n] | b[2 * n + 1] << 8);
        if (!c) {
            break;
        }
        if (c == '\r' || c == '\n') {
            ended = 1;
        } else if (ended || (c < 0x20 && c != '\t')) {
            return 0;
        }
    }
    return n;
}

/* One word from the file path nodes (media type 4, subtype 4) of the device
 * path at `node`, joined by backslashes: the image's path, empty without
 * one. */
static inline void os_args_path(struct os_args *a, const unsigned char *node) {
    size_t at = a->used;
    for (int i = 0; node && i < 64; ++i) {
        size_t len = (size_t)(node[2] | node[3] << 8);
        if (len < 4 || (node[0] == 0x7F && node[1] == 0xFF)) {
            break;
        }
        if (node[0] == 4 && node[1] == 4) {
            struct os_args_src s = {node + 4, (len - 4) / 2, 0, 1};
            uint32_t           c = os_args_next(&s);
            if (c && c != '\\' && a->used > at && a->text[a->used - 1] != '\\') {
                os_args_byte(a, '\\');
            }
            for (; c; c = os_args_next(&s)) {
                os_args_put(a, c, 1);
            }
        }
        node += len;
    }
    os_args_end(a, at);
}

/* --- Multiboot ----------------------------------------------------------- */

/* whether the `n` bytes at `s` start with `p` */
static inline int os_args_starts(const char *s, size_t n, const char *p) {
    size_t i = 0;
    while (p[i] && i < n && s[i] == p[i]) {
        ++i;
    }
    return !p[i];
}

/* A loader's command line. QEMU writes "<kernel> <append>" and iPXE
 * "<uri> <args>", so their first word is argument 0, as it is. GRUB writes
 * the arguments alone, and so is every other loader taken to. */
static inline void os_args_line(struct os_args *a, const char *line, size_t n, const char *loader, size_t loader_n) {
    size_t i = 0;
    if (loader
        && (os_args_starts(loader, loader_n, "iPXE ")
            || (os_args_starts(loader, loader_n, "qemu") && (loader_n == 4 || !loader[4])))) {
        while (i < n && line[i] && line[i] != ' ') {
            ++i;
        }
    }
    os_args_split(a, line, i, 0, OS_ARGS_WHOLE);
    os_args_split(a, line + i, n - i, 0, OS_ARGS_GRUB);
}

/* a copy: a loader's field need not be aligned, and it is bytes */
static inline uint32_t os_args_le32(const unsigned char *p) {
    uint32_t v;
    __builtin_memcpy(&v, p, sizeof v);
    return v;
}

/* From a Multiboot or Multiboot2 loader's EAX and EBX; nothing for another
 * magic. */
static inline void os_args_multiboot(struct os_args *a, uint32_t magic, uintptr_t info) {
    const unsigned char *h    = (const unsigned char *)info;
    const char          *line = "", *loader = 0;
    size_t               n = 0, loader_n = 0;
    if (magic == 0x2BADB002) {
        /* flags, then cmdline at 16 (bit 2) and the loader's name at 64 (bit 9) */
        uint32_t flags = os_args_le32(h);
        if (flags & 1u << 2) {
            line = (const char *)(uintptr_t)os_args_le32(h + 16);
            n    = (size_t)-1;
        }
        if (flags & 1u << 9) {
            loader   = (const char *)(uintptr_t)os_args_le32(h + 64);
            loader_n = (size_t)-1;
        }
    } else if (magic == 0x36D76289) {
        /* total size, then tags {type, size} on 8-byte boundaries: 1 the
         * command line, 2 the loader's name, 0 the end */
        uint32_t total = os_args_le32(h);
        for (uint32_t t = 8; total >= 8 && t <= total - 8;) {
            uint32_t type = os_args_le32(h + t), size = os_args_le32(h + t + 4);
            if (!type || size < 8 || size > total - t) {
                break;
            }
            if (type == 1) {
                line = (const char *)h + t + 8;
                n    = size - 8;
            } else if (type == 2) {
                loader   = (const char *)h + t + 8;
                loader_n = size - 8;
            }
            t += (size + 7) & ~7u;
        }
    } else {
        return;
    }
    os_args_line(a, line, n, loader, loader_n);
}

/* --- device tree --------------------------------------------------------- */

static inline int os_args_chosen(void *a, const struct os_fdt_at *at) {
    if (at->prop && at->depth == 2 && os_fdt_same(at->names[2], "chosen") && os_fdt_same(at->prop, "bootargs")) {
        os_args_split((struct os_args *)a, at->val, at->len, 0, OS_ARGS_GRUB);
        return 1;
    }
    return 0;
}

/* The device tree's /chosen/bootargs, behind an empty argument 0. */
static inline void os_args_fdt(struct os_args *a, const void *fdt) {
    os_args_split(a, "", 0, 0, OS_ARGS_WHOLE);
    os_fdt_walk(fdt, os_args_chosen, a);
}

#endif
