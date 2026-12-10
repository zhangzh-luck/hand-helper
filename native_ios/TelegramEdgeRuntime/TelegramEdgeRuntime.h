#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>

NS_ASSUME_NONNULL_BEGIN
FOUNDATION_EXPORT CALayer * _Nullable TGECreateBackdrop(void);
FOUNDATION_EXPORT BOOL TGEInstallBlur(CALayer *layer, CGFloat radius, CGImageRef _Nullable mask, BOOL modern, BOOL transparent);
FOUNDATION_EXPORT BOOL TGESetContentBlur(CALayer *layer, CGFloat radius);
NS_ASSUME_NONNULL_END
