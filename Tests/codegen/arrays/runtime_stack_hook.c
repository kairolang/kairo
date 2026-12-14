/* Corpus for the runtime_*_run.k tests that need the stack path: the
 * stack-limit hook a program may define (a strong definition replaces the
 * weak one every Kairo object carries). Reports the lowest address of the
 * calling thread's stack. */
#define _GNU_SOURCE
#include <pthread.h>
#include <stdbool.h>
#include <stdint.h>

int kairo_test_stack_queries = 0;

bool __kairo_stack_query(uintptr_t *low) {
    pthread_attr_t a;
    void *addr;
    size_t size;
    ++kairo_test_stack_queries;
    if (pthread_getattr_np(pthread_self(), &a) != 0) return false;
    pthread_attr_getstack(&a, &addr, &size);
    pthread_attr_destroy(&a);
    *low = (uintptr_t)addr;
    return true;
}
