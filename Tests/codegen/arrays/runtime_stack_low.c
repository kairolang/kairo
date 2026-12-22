/* Corpus for runtime_fit_check_low_stack_run.k: a stack limit at the bottom
 * of the address space, so every address the stack can reach is above it.
 * Header-free. */
typedef __SIZE_TYPE__ kairo_test_word;

void __kairo_stack_set(kairo_test_word low);

void kairo_test_low_limit(void) {
    __kairo_stack_set(1);
}
