/* C half of threads_low_program.k (no RUN line). PAD bytes of zeros move the
 * end of the image, and with it the first whole page after it. */
#include <stddef.h>

void os_rt_say(const unsigned char *msg, size_t len);

#if !defined(PAD)
#define PAD 1
#endif
volatile unsigned char low_pad[PAD];

void low_done(void) {
    static const unsigned char msg[] = "low: threads ran on 4 cores\n";
    low_pad[PAD - 1] = 1;
    os_rt_say(msg, sizeof msg - 1);
}
