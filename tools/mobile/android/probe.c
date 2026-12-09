/* Linux ARM64 user-mode probe. The dynamic linker loads the exact APK library. */
typedef __INT32_TYPE__ jint;

extern jint Java_org_vellum_spike_ReadingLight_adjust(void *, void *, jint, jint);
extern jint Java_org_vellum_spike_ReadingLight_argb(void *, void *, jint);

static long linux_syscall(long number, long arg0, long arg1, long arg2) {
    register long x8 __asm__("x8") = number;
    register long x0 __asm__("x0") = arg0;
    register long x1 __asm__("x1") = arg1;
    register long x2 __asm__("x2") = arg2;
    __asm__ volatile("svc 0" : "+r"(x0) : "r"(x1), "r"(x2), "r"(x8) : "memory");
    return x0;
}

static void exit_probe(int status) {
    linux_syscall(93, status, 0, 0); /* exit */
    __builtin_unreachable();
}

void _start(void) {
    jint output[111 * 5 * 2];
    unsigned index = 0;
    for (jint level = -5; level <= 105; level++) {
        for (jint action = -2; action <= 2; action++) {
            jint result = Java_org_vellum_spike_ReadingLight_adjust(0, 0, level, action);
            output[index++] = result;
            output[index++] = Java_org_vellum_spike_ReadingLight_argb(0, 0, result);
        }
    }

    char *data = (char *)output;
    long remaining = (long)index * sizeof(jint);
    while (remaining > 0) {
        long written = linux_syscall(64, 1, (long)data, remaining); /* write to stdout */
        if (written == -4) continue; /* EINTR */
        if (written <= 0) exit_probe(1);
        data += written;
        remaining -= written;
    }
    exit_probe(0);
}
