/* Runs one failure on a stack of 4096 bytes with an unmapped page below it.
 * argv[1]: assert, or control, a 4096-byte array on that stack. */
#include <stddef.h>
#include <string.h>
#include <sys/mman.h>
#include <ucontext.h>
#include <unistd.h>

void kairo_rt_assert_fail(const unsigned char *at, size_t at_len, const unsigned char *msg, size_t msg_len);

#ifdef TEST_HANDLER
__attribute__((noreturn)) void kairo_crash_handler(const unsigned char *msg, size_t len, int code) {
    (void)!write(2, "handler: ", 9);
    (void)!write(2, msg, len > 40 ? 40 : len);
    (void)!write(2, "\n", 1);
    _exit(code);
}
#endif

static unsigned char message[3000];

static void fail_assert(void) { kairo_rt_assert_fail((const unsigned char *)"here: assert n", 14, message, sizeof(message)); }

__attribute__((noinline)) static void control(void) {
    volatile unsigned char frame[4096];
    for (size_t i = 0; i < sizeof(frame); ++i) {
        frame[i] = message[i % sizeof(message)];
    }

    _exit(frame[0] ? 0 : 1);
}

int main(int argc, char **argv) {
    size_t page = 4096;
    char  *m    = mmap(0, 2 * page, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    mprotect(m, page, PROT_NONE);
    memset(message, 'm', sizeof(message));
    ucontext_t back, on;
    getcontext(&on);
    on.uc_stack.ss_sp   = m + page;
    on.uc_stack.ss_size = page;
    on.uc_link          = &back;
    makecontext(&on, argc > 1 && !strcmp(argv[1], "control") ? control : fail_assert, 0);
    swapcontext(&back, &on);
    return 2;
}
