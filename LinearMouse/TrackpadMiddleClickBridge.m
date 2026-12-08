#import "TrackpadMiddleClickBridge.h"

#import <CoreFoundation/CoreFoundation.h>
#import <dlfcn.h>
#import <os/lock.h>
#include <stdbool.h>
#include <stdint.h>

typedef struct __MTDevice *MTDeviceRef;

typedef struct {
    int32_t frame;
    double timestamp;
    int32_t identifier;
    int32_t state;
    int32_t unknown1;
    int32_t unknown2;
    float normalizedX;
    float normalizedY;
    float zTotal;
    int32_t unknown3;
    int32_t unknown4;
    float size;
    int32_t unknown5;
    float angle;
    float majorAxis;
    float minorAxis;
    float normalizedVector2X;
    float normalizedVector2Y;
    float unknown6;
    int32_t unknown7;
    int32_t unknown8;
} MTTouch;

typedef CFMutableArrayRef (*MTDeviceCreateListFunction)(void);
typedef void (*MTRegisterCallbackFunction)(MTDeviceRef, void (*)(MTDeviceRef, MTTouch *, int32_t, double, int32_t));
typedef void (*MTDeviceControlFunction)(MTDeviceRef, int32_t);
typedef bool (*MTDeviceIsBuiltInFunction)(MTDeviceRef);

static TrackpadTouchFrameCallback activeCallback;
static os_unfair_lock callbackLock = OS_UNFAIR_LOCK_INIT;

static void contactFrameCallback(
    MTDeviceRef device,
    MTTouch *touches,
    int32_t touchCount,
    double timestamp,
    int32_t frame
) {
    (void)device;
    (void)timestamp;
    (void)frame;

    os_unfair_lock_lock(&callbackLock);
    TrackpadTouchFrameCallback callback = activeCallback;
    os_unfair_lock_unlock(&callbackLock);
    if (!callback) return;

    if (touchCount <= 0 || !touches) {
        callback(0, 0, 0);
        return;
    }

    // Only read the first touch. Newer macOS versions changed the internal
    // stride of MTTouch, so indexing later contacts can read invalid memory.
    // The system-provided count remains reliable; the first contact supplies
    // enough position data to reject swipes before synthesizing a click.
    const int32_t state = touches[0].state;
    const BOOL active = state == 3 || state == 4 || state == 5;
    callback(active ? (int)touchCount : 0, touches[0].normalizedX, touches[0].normalizedY);
}

@implementation TrackpadMiddleClickBridge {
    void *_framework;
    NSArray *_devices;
    MTRegisterCallbackFunction _registerCallback;
    MTRegisterCallbackFunction _unregisterCallback;
    MTDeviceCreateListFunction _createDeviceList;
    MTDeviceControlFunction _startDevice;
    MTDeviceControlFunction _stopDevice;
    MTDeviceIsBuiltInFunction _isBuiltIn;
}

- (BOOL)loadFramework {
    if (_framework) return YES;

    _framework = dlopen(
        "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport",
        RTLD_NOW | RTLD_LOCAL
    );
    if (!_framework) return NO;

    _createDeviceList = (MTDeviceCreateListFunction)dlsym(_framework, "MTDeviceCreateList");
    _registerCallback = (MTRegisterCallbackFunction)dlsym(_framework, "MTRegisterContactFrameCallback");
    _unregisterCallback = (MTRegisterCallbackFunction)dlsym(_framework, "MTUnregisterContactFrameCallback");
    _startDevice = (MTDeviceControlFunction)dlsym(_framework, "MTDeviceStart");
    _stopDevice = (MTDeviceControlFunction)dlsym(_framework, "MTDeviceStop");
    _isBuiltIn = (MTDeviceIsBuiltInFunction)dlsym(_framework, "MTDeviceIsBuiltIn");

    return _createDeviceList && _registerCallback && _unregisterCallback && _startDevice && _stopDevice && _isBuiltIn;
}

- (BOOL)startWithCallback:(TrackpadTouchFrameCallback)callback {
    [self stop];
    if (![self loadFramework] || !callback) return NO;

    os_unfair_lock_lock(&callbackLock);
    activeCallback = [callback copy];
    os_unfair_lock_unlock(&callbackLock);

    CFMutableArrayRef deviceListRef = _createDeviceList();
    if (!deviceListRef) {
        [self stop];
        return NO;
    }

    NSArray *deviceList = CFBridgingRelease(deviceListRef);
    NSMutableArray *startedDevices = [NSMutableArray array];
    for (id device in deviceList) {
        MTDeviceRef deviceRef = (__bridge MTDeviceRef)device;
        if (!_isBuiltIn(deviceRef)) continue;
        _registerCallback(deviceRef, contactFrameCallback);
        _startDevice(deviceRef, 0);
        [startedDevices addObject:device];
    }

    _devices = startedDevices;
    if (_devices.count == 0) {
        [self stop];
        return NO;
    }
    return YES;
}

- (void)stop {
    NSArray *devices = _devices;
    _devices = @[];

    for (id device in devices) {
        MTDeviceRef deviceRef = (__bridge MTDeviceRef)device;
        if (_unregisterCallback) _unregisterCallback(deviceRef, contactFrameCallback);
        if (_stopDevice) _stopDevice(deviceRef, 0);
    }

    os_unfair_lock_lock(&callbackLock);
    activeCallback = nil;
    os_unfair_lock_unlock(&callbackLock);
}

- (void)dealloc {
    [self stop];
    if (_framework) dlclose(_framework);
}

@end
