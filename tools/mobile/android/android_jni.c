/* Primitive JNI methods. The Android VM supplies the environment and class handles. */
typedef __INT32_TYPE__ jint;

extern jint light_adjust(jint level, jint direction);
extern jint light_argb(jint level);

__attribute__((visibility("default")))
jint Java_org_vellum_spike_ReadingLight_adjust(void *env, void *type, jint level, jint direction) {
    return light_adjust(level, direction);
}

__attribute__((visibility("default")))
jint Java_org_vellum_spike_ReadingLight_argb(void *env, void *type, jint level) {
    return light_argb(level);
}
