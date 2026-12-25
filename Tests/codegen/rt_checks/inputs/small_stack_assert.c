/* boom on a stack of exactly `bytes` with an unmapped page below it */
#define _GNU_SOURCE
#include <sys/mman.h>
#include <ucontext.h>

void boom(void);

void run_boom_on(size_t bytes) {
    size_t page = 4096, n = (bytes + page - 1) / page * page;
    char  *m    = mmap(0, n + page, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    mprotect(m, page, PROT_NONE);
    ucontext_t back, on;
    getcontext(&on);
    on.uc_stack.ss_sp   = m + page;
    on.uc_stack.ss_size = n;
    on.uc_link          = &back;
    makecontext(&on, boom, 0);
    swapcontext(&back, &on);
}
