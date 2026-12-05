/* KAIRO_ORDER_X as the C side sees it after --cxx-define / --cxx-undefine:
   its value, or 0 when it ends up undefined. */
#ifdef KAIRO_ORDER_X
static inline int kairo_order_value(void) { return KAIRO_ORDER_X; }
#else
static inline int kairo_order_value(void) { return 0; }
#endif
