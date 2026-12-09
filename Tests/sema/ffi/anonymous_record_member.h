/* Unnamed records inside imported C structs. */
typedef struct {
    int code;
} Completion;

/* A named field of an unnamed union type (EDK2's EFI_TCP4_IO_TOKEN shape). */
typedef struct {
    Completion done;
    union {
        int  *rx;
        long *tx;
    } packet;
} IoToken;

/* C11 anonymous members, promoted into the parent, nested too. */
struct Outer {
    int tag;
    union {
        int   a;
        float f;
    };
    struct {
        int x;
        union {
            int  deep;
            char c;
        };
    };
};
