/* ----------------------------------------------------------------------- *
 *   stack_limit.c: the stack limit of runtime arrays
 *
 *   The slot __kairo_stack_low, the hook __kairo_stack_query, the linker
 *   script's floor __kairo_stack_floor, __kairo_stack_set and the fit
 *   check's cold path __kairo_stack_slow. Names and C ABI are fixed: the os
 *   layer, an RTOS port or a program binds the hook, and code that switches
 *   stacks calls __kairo_stack_set. A Kairo object that uses a runtime array
 *   declares the slot and the cold path and inlines the fit check's fast
 *   test; this file defines them once per link.
 *
 *   The driver compiles it for every link that has Kairo objects, with no
 *   OS and under the bare flags too, and links it lazily: only an object
 *   with a runtime array names these symbols, and the cold path calls that
 *   object's __kairo_rta_bytes, the overflow check and crash routing the
 *   program was built with. The driver also passes the build's cap and
 *   margin (__KAIRO_RTA_CAP__, __KAIRO_RTA_MARGIN__) and, where the program
 *   runs one thread with no TLS (--freestanding), __KAIRO_RTA_PLAIN_SLOT__.
 *   A driver that passes no cap writes these entities into each object
 *   itself; for it this file compiles to nothing, so a newer library root
 *   still links under an older compiler.
 *
 *   No header: it compiles with no C library, on every target and under
 *   every flag set the runtime's C gets (kernel code model, soft float).
 *
 *   Part of the Kairo Project, under the Apache License v2.0 with the
 *   Kairo Runtime Library Exception.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------ */

#ifdef __KAIRO_RTA_CAP__

/* an address as a number: usize is the width of an address on every target */
typedef __SIZE_TYPE__ kairo_rt_word;

/* the lowest address a runtime array may reach, margin included; all ones
   while unset, so the fast test fails closed and the cold path sets it */
#ifdef __KAIRO_RTA_PLAIN_SLOT__
kairo_rt_word __kairo_stack_low = ~(kairo_rt_word)0;
#else
_Thread_local kairo_rt_word __kairo_stack_low = ~(kairo_rt_word)0;
#endif

/* "no limit known": a strong definition anywhere in the program wins, and
   of two weak ones the link keeps the first, the os layer's start code */
__attribute__((weak)) _Bool __kairo_stack_query(kairo_rt_word *low) {
    (void)low;
    return 0;
}

#ifdef __ELF__
/* placed by a linker script at the stack's lowest address; null when none */
extern char __kairo_stack_floor[] __attribute__((weak));
#endif

void __kairo_stack_set(kairo_rt_word low) {
    __kairo_stack_low = low;
}

/* the program's: len * size, or the program stops with its crash routing.
   Only the cold path calls it, and only an object with a runtime array calls
   the cold path; every such object defines it. C code that calls
   __kairo_stack_set in a program with no runtime array links this file with
   no definition: on ELF and COFF the weak reference then resolves to null and
   is never called. ld64 refuses an undefined weak reference and wasm is
   unchecked: both keep it strong, so there such a program links only with a
   runtime array of its own */
#if defined(__ELF__) || defined(_WIN32) || defined(__UEFI__)
__attribute__((weak))
#endif
kairo_rt_word __kairo_rta_bytes(kairo_rt_word len, kairo_rt_word size);

/* the fit check's slow half: sets the slot on the thread's first call, then
   both tests again. No hook and no floor leaves the slot at all ones less
   one: every later fast test fails here, and each array takes the heap */
__attribute__((cold, noinline)) _Bool __kairo_stack_slow(kairo_rt_word len, kairo_rt_word size) {
    kairo_rt_word bytes = __kairo_rta_bytes(len, size);
    if (bytes == 0) {
        return 1;
    }

    kairo_rt_word sp = (kairo_rt_word)__builtin_frame_address(0);
    if (__kairo_stack_low == ~(kairo_rt_word)0) {
        kairo_rt_word lo = 0;
        if (__kairo_stack_query(&lo)) {
        }
#ifdef __ELF__
        else if (__kairo_stack_floor) {
            lo = (kairo_rt_word)__kairo_stack_floor;
        }
#endif
        else {
            __kairo_stack_low = ~(kairo_rt_word)0 - 1;
            return 0;
        }

#ifdef __KAIRO_STACK_SIZE__
        /* the stack budget caps what a hook reports, counted from the first
           query's frame, the closest this side has to the stack's top */
        if (sp > (kairo_rt_word)(__KAIRO_STACK_SIZE__) && lo < sp - (kairo_rt_word)(__KAIRO_STACK_SIZE__)) {
            lo = sp - (kairo_rt_word)(__KAIRO_STACK_SIZE__);
        }
#endif
        __kairo_stack_low = lo + (kairo_rt_word)(__KAIRO_RTA_MARGIN__);
    }

    return bytes <= (kairo_rt_word)(__KAIRO_RTA_CAP__) && bytes <= sp && sp - bytes >= __kairo_stack_low;
}

#endif
