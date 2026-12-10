// Adapted 2026-12-09 from Telegram-iOS, GPL-2.0-or-later:
// UIKitRuntimeUtils/Source/UIKitRuntimeUtils/UIKitUtils.m and
// TelegramUI/Components/GlassBackgroundComponent/Sources/LegacyGlassView.swift.
// Revision 4334a025cfdfcbf10ed5d98d5f07914797e7c19f.
// Added selector checks and exception containment for unsupported OS versions.
#import "TelegramEdgeRuntime.h"
#import <objc/message.h>

CALayer *TGECreateBackdrop(void) {
    @try {
        Class cls = NSClassFromString(@"CABackdropLayer");
        if (!cls || ![cls isSubclassOfClass:CALayer.class]) return nil;
        CALayer *layer = [[cls alloc] init];
        if (![layer respondsToSelector:NSSelectorFromString(@"setScale:")]) return nil;
        [layer setValue:@0.5 forKey:@"scale"];
        return layer;
    } @catch (NSException *exception) { return nil; }
}

BOOL TGEInstallBlur(CALayer *layer, CGFloat radius, CGImageRef mask, BOOL modern, BOOL transparent) {
    @try {
        Class cls = NSClassFromString(@"CAFilter");
        SEL selector = NSSelectorFromString(@"filterWithName:");
        if (!cls || ![cls respondsToSelector:selector]) return NO;
        id filter = ((id (*)(id, SEL, id))objc_msgSend)(cls, selector, @"variableBlur");
        if (!filter) return NO;
        [filter setValue:@(radius) forKey:@"inputRadius"];
        [filter setValue:@YES forKey:transparent ? @"inputNormalizeEdgesTransparent" : @"inputNormalizeEdges"];
        if (modern) [filter setValue:@"mask_source" forKey:@"inputSourceSublayerName"];
        else if (mask) [filter setValue:(__bridge id)mask forKey:@"inputMaskImage"];
        else return NO;
        [layer setValue:@[filter] forKey:@"filters"];
        return YES;
    } @catch (NSException *exception) { return NO; }
}

// Telegram's in-place content blur uses Core Animation's gaussianBlur filter.
// A failed private configuration is discarded and never blocks the control.
BOOL TGESetContentBlur(CALayer *layer, CGFloat radius) {
    @try {
        if (radius <= 0.001) { [layer setValue:nil forKey:@"filters"]; return YES; }
        Class cls = NSClassFromString(@"CAFilter");
        SEL selector = NSSelectorFromString(@"filterWithName:");
        if (!cls || ![cls respondsToSelector:selector]) return NO;
        id filter = ((id (*)(id, SEL, id))objc_msgSend)(cls, selector, @"gaussianBlur");
        if (!filter) return NO;
        [filter setValue:@(radius) forKey:@"inputRadius"];
        [layer setValue:@[filter] forKey:@"filters"];
        return YES;
    } @catch (NSException *exception) { return NO; }
}
