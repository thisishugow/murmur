// 預設輸出裝置靜音橋接：只用公開 CoreAudio API，裝置一律以 UID 辨識。
// 回傳值：state -1 找不到裝置、-2 不支援靜音（無屬性或不可設定）、0 未靜音、1 已靜音。
#import <CoreAudio/CoreAudio.h>
#import <Foundation/Foundation.h>
#include <string.h>

static const AudioObjectPropertyAddress kMute = {
    kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput, kAudioObjectPropertyElementMain};

static AudioDeviceID device_for_uid(const char *uid) {
    if (!uid) return kAudioObjectUnknown;
    CFStringRef key = CFStringCreateWithCString(NULL, uid, kCFStringEncodingUTF8);
    if (!key) return kAudioObjectUnknown;
    AudioDeviceID device = kAudioObjectUnknown;
    AudioValueTranslation translation = {&key, sizeof(key), &device, sizeof(device)};
    UInt32 size = sizeof(translation);
    AudioObjectPropertyAddress address = {kAudioHardwarePropertyDeviceForUID,
                                          kAudioObjectPropertyScopeGlobal,
                                          kAudioObjectPropertyElementMain};
    OSStatus status = AudioObjectGetPropertyData(kAudioObjectSystemObject, &address, 0, NULL, &size,
                                                 &translation);
    CFRelease(key);
    return status == noErr ? device : kAudioObjectUnknown;
}

int murmur_output_default_uid(char *buffer, size_t capacity) {
    AudioDeviceID device = kAudioObjectUnknown;
    UInt32 size = sizeof(device);
    AudioObjectPropertyAddress address = {kAudioHardwarePropertyDefaultOutputDevice,
                                          kAudioObjectPropertyScopeGlobal,
                                          kAudioObjectPropertyElementMain};
    if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &address, 0, NULL, &size, &device) !=
            noErr ||
        device == kAudioObjectUnknown)
        return -1;
    CFStringRef uid = NULL;
    size = sizeof(uid);
    address.mSelector = kAudioDevicePropertyDeviceUID;
    if (AudioObjectGetPropertyData(device, &address, 0, NULL, &size, &uid) != noErr || !uid)
        return -1;
    BOOL ok = CFStringGetCString(uid, buffer, (CFIndex)capacity, kCFStringEncodingUTF8);
    CFRelease(uid);
    return ok ? 0 : -1;
}

int murmur_output_mute_state(const char *uid) {
    AudioDeviceID device = device_for_uid(uid);
    if (device == kAudioObjectUnknown) return -1;
    Boolean settable = false;
    if (!AudioObjectHasProperty(device, &kMute) ||
        AudioObjectIsPropertySettable(device, &kMute, &settable) != noErr || !settable)
        return -2;
    UInt32 value = 0, size = sizeof(value);
    if (AudioObjectGetPropertyData(device, &kMute, 0, NULL, &size, &value) != noErr) return -2;
    return value ? 1 : 0;
}

int murmur_output_set_mute(const char *uid, int muted) {
    AudioDeviceID device = device_for_uid(uid);
    if (device == kAudioObjectUnknown) return -1;
    UInt32 value = muted ? 1 : 0;
    return AudioObjectSetPropertyData(device, &kMute, 0, NULL, sizeof(value), &value) == noErr ? 0
                                                                                                 : -1;
}
