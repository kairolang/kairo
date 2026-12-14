__attribute__((weak)) int kairo_weak_dup(void) { return 1; }
int weak_dup_b(void) { return kairo_weak_dup(); }
