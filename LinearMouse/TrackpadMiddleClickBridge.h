#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^TrackpadTouchFrameCallback)(int touchCount, float normalizedX, float normalizedY);

@interface TrackpadMiddleClickBridge : NSObject

- (BOOL)startWithCallback:(TrackpadTouchFrameCallback)callback;
- (void)stop;

@end

NS_ASSUME_NONNULL_END
