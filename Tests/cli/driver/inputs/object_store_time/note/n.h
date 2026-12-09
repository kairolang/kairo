/* A build stamp would use __DATE__ or __TIMESTAMP__ here; this header
   expands neither. */
#ifdef __TIME__
static inline int named(void) { return sizeof("__DATE__ __TIME__") > 0 ? 3 : 0; }
#else
static inline int named(void) { return 4; }
#endif
