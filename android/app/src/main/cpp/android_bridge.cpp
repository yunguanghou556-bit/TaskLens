#include <jni.h>
#include <android/bitmap.h>
#include "image.h"

extern "C" JNIEXPORT jint JNICALL
Java_com_tasklens_app_NativeImage_prepare(JNIEnv *env, jobject, jobject bitmap) {
    AndroidBitmapInfo info{};
    if (AndroidBitmap_getInfo(env, bitmap, &info) != ANDROID_BITMAP_RESULT_SUCCESS ||
        info.format != ANDROID_BITMAP_FORMAT_RGBA_8888) return 0;
    void *raw = nullptr;
    if (AndroidBitmap_lockPixels(env, bitmap, &raw) != ANDROID_BITMAP_RESULT_SUCCESS) return 0;
    int quality = prepare_rgba(static_cast<uint8_t *>(raw), info.width, info.height, info.stride);
    AndroidBitmap_unlockPixels(env, bitmap);
    return quality;
}
