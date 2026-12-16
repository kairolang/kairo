/* Corpus for runtime_stack_rt_run.k: code that moves the program to a stack
 * the limit does not describe sets the slot through __kairo_stack_set. All
 * ones less one is a limit no stack reaches. Header-free. */
typedef __SIZE_TYPE__ kairo_test_word;

void __kairo_stack_set(kairo_test_word low);

void kairo_test_no_stack(void) {
    __kairo_stack_set(~(kairo_test_word)0 - 1);
}
