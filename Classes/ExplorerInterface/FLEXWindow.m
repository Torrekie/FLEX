//
//  FLEXWindow.m
//  Flipboard
//
//  Created by Ryan Olson on 4/13/14.
//  Copyright (c) 2020 FLEX Team. All rights reserved.
//

#import "FLEXWindow.h"
#import "FLEXUtility.h"
#import <objc/message.h>
#import <objc/runtime.h>

static BOOL FLEXIsSystemInputWindow(UIWindow *window) {
    NSString *className = NSStringFromClass(window.class);
    return [className containsString:@"Keyboard"] ||
        [className containsString:@"TextEffects"] ||
        [className containsString:@"Input"];
}

static CGFloat FLEXOverlayWindowLevel(void) {
    return UIWindowLevelAlert - 1.0;
}

static CGFloat FLEXMaximumAppWindowLevel(void) {
    return FLEXOverlayWindowLevel() - 1.0;
}

static CGFloat FLEXPreferredWindowLevel(void) {
    return FLEXOverlayWindowLevel();
}

static BOOL FLEXHasVisibleWindow(void) {
    for (UIWindow *window in UIApplication.sharedApplication.windows) {
        if ([window isKindOfClass:FLEXWindow.class] && !window.hidden && window.alpha > 0.0) {
            return YES;
        }
    }

    return NO;
}

static BOOL FLEXShouldConstrainAppWindow(UIWindow *window) {
    return window &&
        ![window isKindOfClass:FLEXWindow.class] &&
        !FLEXIsSystemInputWindow(window) &&
        FLEXHasVisibleWindow();
}

static NSMapTable<UIWindow *, NSNumber *> *FLEXConstrainedAppWindowLevels(void) {
    static NSMapTable<UIWindow *, NSNumber *> *levels = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        levels = [NSMapTable weakToStrongObjectsMapTable];
    });
    return levels;
}

static BOOL FLEXIsApplyingWindowLevelConstraint = NO;

static void FLEXRememberRequestedWindowLevel(UIWindow *window, CGFloat level) {
    if (!window || FLEXIsApplyingWindowLevelConstraint) {
        return;
    }

    [FLEXConstrainedAppWindowLevels() setObject:@(level) forKey:window];
}

static CGFloat FLEXConstrainedWindowLevel(UIWindow *window, CGFloat requestedLevel) {
    if (!FLEXShouldConstrainAppWindow(window)) {
        return requestedLevel;
    }

    if (requestedLevel < FLEXOverlayWindowLevel()) {
        if (!FLEXIsApplyingWindowLevelConstraint) {
            [FLEXConstrainedAppWindowLevels() removeObjectForKey:window];
        }
        return requestedLevel;
    }

    FLEXRememberRequestedWindowLevel(window, requestedLevel);
    return FLEXMaximumAppWindowLevel();
}

static void FLEXConstrainVisibleAppWindowsBelowFLEX(void) {
    if (!FLEXHasVisibleWindow()) {
        return;
    }

    CGFloat maximumLevel = FLEXMaximumAppWindowLevel();
    for (UIWindow *window in UIApplication.sharedApplication.windows) {
        if (!FLEXShouldConstrainAppWindow(window) || window.hidden || window.alpha <= 0.0 || window.windowLevel < FLEXOverlayWindowLevel()) {
            continue;
        }

        FLEXRememberRequestedWindowLevel(window, window.windowLevel);
        FLEXIsApplyingWindowLevelConstraint = YES;
        window.windowLevel = maximumLevel;
        FLEXIsApplyingWindowLevelConstraint = NO;
    }
}

static void FLEXRestoreConstrainedAppWindowLevelsIfNeeded(void) {
    if (FLEXHasVisibleWindow()) {
        return;
    }

    NSMapTable<UIWindow *, NSNumber *> *levels = FLEXConstrainedAppWindowLevels();
    NSArray<UIWindow *> *windows = levels.keyEnumerator.allObjects;
    for (UIWindow *window in windows) {
        NSNumber *level = [levels objectForKey:window];
        if (!window || !level || [window isKindOfClass:FLEXWindow.class] || FLEXIsSystemInputWindow(window)) {
            continue;
        }

        FLEXIsApplyingWindowLevelConstraint = YES;
        window.windowLevel = level.doubleValue;
        FLEXIsApplyingWindowLevelConstraint = NO;
    }

    [levels removeAllObjects];
}

static void FLEXRaiseVisibleWindows(void) {
    FLEXConstrainVisibleAppWindowsBelowFLEX();
    CGFloat level = FLEXPreferredWindowLevel();
    for (UIWindow *window in UIApplication.sharedApplication.windows) {
        if ([window isKindOfClass:FLEXWindow.class] && !window.hidden && window.alpha > 0.0) {
            window.windowLevel = level;
        }
    }
}

static CGPoint FLEXPointForTouchInWindow(UITouch *touch, UIWindow *window) {
    UIWindow *touchWindow = touch.window;
    if (touchWindow && touchWindow != window) {
        CGPoint pointInTouchWindow = [touch locationInView:touchWindow];
        return [window convertPoint:pointInTouchWindow fromWindow:touchWindow];
    }

    return [touch locationInView:window];
}

static NSHashTable<UITouch *> *FLEXTouchesHandledByFLEX(void) {
    static NSHashTable<UITouch *> *touches = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        touches = [NSHashTable hashTableWithOptions:NSPointerFunctionsWeakMemory | NSPointerFunctionsObjectPointerPersonality];
    });
    return touches;
}

static FLEXWindow *FLEXVisibleWindowForTouch(UITouch *touch, UIEvent *event, BOOL requirePointInside) {
    if (FLEXIsSystemInputWindow(touch.window)) {
        return nil;
    }

    if ([touch.window isKindOfClass:FLEXWindow.class]) {
        FLEXWindow *window = (id)touch.window;
        if (!requirePointInside) {
            return window;
        }

        CGPoint point = FLEXPointForTouchInWindow(touch, window);
        return [window pointInside:point withEvent:event] ? window : nil;
    }

    for (UIWindow *candidate in UIApplication.sharedApplication.windows.reverseObjectEnumerator) {
        if (![candidate isKindOfClass:FLEXWindow.class] || candidate.hidden || candidate.alpha <= 0.0) {
            continue;
        }

        FLEXWindow *window = (id)candidate;
        if (!requirePointInside) {
            return window;
        }

        CGPoint point = FLEXPointForTouchInWindow(touch, window);
        if ([window pointInside:point withEvent:event]) {
            return window;
        }
    }

    return nil;
}

static FLEXWindow *FLEXWindowHandlingTouch(UITouch *touch, UIEvent *event) {
    if ([FLEXTouchesHandledByFLEX() containsObject:touch]) {
        return FLEXVisibleWindowForTouch(touch, event, NO);
    }

    FLEXWindow *window = FLEXVisibleWindowForTouch(touch, event, YES);
    if (window && touch.phase == UITouchPhaseBegan) {
        [FLEXTouchesHandledByFLEX() addObject:touch];
    }

    return window;
}

static void FLEXStopTrackingFinishedTouches(UIEvent *event) {
    for (UITouch *touch in event.allTouches) {
        if (touch.phase == UITouchPhaseEnded || touch.phase == UITouchPhaseCancelled) {
            [FLEXTouchesHandledByFLEX() removeObject:touch];
        }
    }
}

static BOOL FLEXConsumeEventIfNeeded(UIEvent *event) {
    if (event.type != UIEventTypeTouches) {
        return NO;
    }

    NSSet<UITouch *> *touches = event.allTouches;
    if (touches.count == 0) {
        return NO;
    }

    NSMutableOrderedSet<FLEXWindow *> *flexWindows = [NSMutableOrderedSet orderedSet];
    for (UITouch *touch in touches) {
        FLEXWindow *window = FLEXWindowHandlingTouch(touch, event);
        if (window) {
            [flexWindows addObject:window];
        }
    }

    if (flexWindows.count == 0) {
        return NO;
    }

    for (FLEXWindow *window in flexWindows) {
        [window sendEvent:event];
    }
    FLEXStopTrackingFinishedTouches(event);
    return YES;
}

static BOOL FLEXShouldSuppressEventForNonFLEXWindow(UIWindow *receivingWindow, UIEvent *event) {
    if ([receivingWindow isKindOfClass:FLEXWindow.class] || event.type != UIEventTypeTouches) {
        return NO;
    }

    for (UITouch *touch in event.allTouches) {
        if (FLEXWindowHandlingTouch(touch, event)) {
            FLEXStopTrackingFinishedTouches(event);
            return YES;
        }
    }

    return NO;
}

static NSMutableDictionary<NSString *, NSValue *> *FLEXInstalledApplicationEventFilterIMPs(void) {
    static NSMutableDictionary<NSString *, NSValue *> *imps = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        imps = [NSMutableDictionary new];
    });
    return imps;
}

static NSMutableDictionary<NSString *, NSValue *> *FLEXInstalledWindowEventFilterIMPs(void) {
    static NSMutableDictionary<NSString *, NSValue *> *imps = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        imps = [NSMutableDictionary new];
    });
    return imps;
}

static NSMutableDictionary<NSString *, NSValue *> *FLEXInstalledWindowLevelSetterIMPs(void) {
    static NSMutableDictionary<NSString *, NSValue *> *imps = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        imps = [NSMutableDictionary new];
    });
    return imps;
}

static NSMutableDictionary<NSString *, NSValue *> *FLEXInstalledWindowHiddenSetterIMPs(void) {
    static NSMutableDictionary<NSString *, NSValue *> *imps = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        imps = [NSMutableDictionary new];
    });
    return imps;
}

static Class FLEXClassImplementingSelector(Class cls, SEL selector) {
    for (Class candidate = cls; candidate; candidate = class_getSuperclass(candidate)) {
        unsigned int methodCount = 0;
        Method *methods = class_copyMethodList(candidate, &methodCount);
        BOOL implementsSelector = NO;

        for (unsigned int idx = 0; idx < methodCount; idx++) {
            if (method_getName(methods[idx]) == selector) {
                implementsSelector = YES;
                break;
            }
        }

        free(methods);

        if (implementsSelector) {
            return candidate;
        }
    }

    return Nil;
}

static void FLEXInstallApplicationEventFilterOnClass(Class cls) {
    if (!cls) {
        return;
    }

    SEL originalSelector = @selector(sendEvent:);
    Method originalMethod = class_getInstanceMethod(cls, originalSelector);
    if (!originalMethod) {
        return;
    }

    NSString *className = NSStringFromClass(cls);
    NSMutableDictionary<NSString *, NSValue *> *installedIMPs = FLEXInstalledApplicationEventFilterIMPs();
    IMP currentIMP = method_getImplementation(originalMethod);
    if ([installedIMPs[className] pointerValue] == currentIMP) {
        return;
    }

    SEL swizzledSelector = [FLEXUtility swizzledSelectorForSelector:originalSelector];

    void (^sendEventBlock)(UIApplication *, UIEvent *) = ^(UIApplication *application, UIEvent *event) {
        if (FLEXConsumeEventIfNeeded(event)) {
            return;
        }

        ((void(*)(id, SEL, id))objc_msgSend)(application, swizzledSelector, event);
    };

    IMP implementation = imp_implementationWithBlock(sendEventBlock);
    const char *types = method_getTypeEncoding(originalMethod);
    class_addMethod(cls, swizzledSelector, implementation, types);

    Method swizzledMethod = class_getInstanceMethod(cls, swizzledSelector);
    if (!swizzledMethod) {
        return;
    }

    method_exchangeImplementations(originalMethod, swizzledMethod);
    installedIMPs[className] = [NSValue valueWithPointer:implementation];
}

static void FLEXInstallWindowEventFilterOnClass(Class cls) {
    if (!cls) {
        return;
    }

    NSString *className = NSStringFromClass(cls);
    NSMutableDictionary<NSString *, NSValue *> *installedIMPs = FLEXInstalledWindowEventFilterIMPs();
    SEL originalSelector = @selector(sendEvent:);
    Method originalMethod = class_getInstanceMethod(cls, originalSelector);
    if (!originalMethod) {
        return;
    }

    IMP currentIMP = method_getImplementation(originalMethod);
    if ([installedIMPs[className] pointerValue] == currentIMP) {
        return;
    }

    SEL swizzledSelector = [FLEXUtility swizzledSelectorForSelector:originalSelector];

    void (^sendEventBlock)(UIWindow *, UIEvent *) = ^(UIWindow *window, UIEvent *event) {
        if (FLEXShouldSuppressEventForNonFLEXWindow(window, event)) {
            return;
        }

        ((void(*)(id, SEL, id))objc_msgSend)(window, swizzledSelector, event);
    };

    IMP implementation = imp_implementationWithBlock(sendEventBlock);
    const char *types = method_getTypeEncoding(originalMethod);
    class_addMethod(cls, swizzledSelector, implementation, types);

    Method swizzledMethod = class_getInstanceMethod(cls, swizzledSelector);
    if (!swizzledMethod) {
        return;
    }

    method_exchangeImplementations(originalMethod, swizzledMethod);
    installedIMPs[className] = [NSValue valueWithPointer:implementation];
}

static void FLEXInstallWindowLevelSetterHookOnClass(Class cls) {
    if (!cls) {
        return;
    }

    NSString *className = NSStringFromClass(cls);
    NSMutableDictionary<NSString *, NSValue *> *installedIMPs = FLEXInstalledWindowLevelSetterIMPs();
    SEL originalSelector = @selector(setWindowLevel:);
    Method originalMethod = class_getInstanceMethod(cls, originalSelector);
    if (!originalMethod) {
        return;
    }

    IMP currentIMP = method_getImplementation(originalMethod);
    if ([installedIMPs[className] pointerValue] == currentIMP) {
        return;
    }

    SEL swizzledSelector = [FLEXUtility swizzledSelectorForSelector:originalSelector];

    void (^setWindowLevelBlock)(UIWindow *, CGFloat) = ^(UIWindow *window, CGFloat level) {
        CGFloat constrainedLevel = FLEXConstrainedWindowLevel(window, level);
        ((void(*)(id, SEL, CGFloat))objc_msgSend)(window, swizzledSelector, constrainedLevel);

        if (!FLEXIsApplyingWindowLevelConstraint && ![window isKindOfClass:FLEXWindow.class] && !FLEXIsSystemInputWindow(window)) {
            FLEXRaiseVisibleWindows();
        }
    };

    IMP implementation = imp_implementationWithBlock(setWindowLevelBlock);
    const char *types = method_getTypeEncoding(originalMethod);
    class_addMethod(cls, swizzledSelector, implementation, types);

    Method swizzledMethod = class_getInstanceMethod(cls, swizzledSelector);
    if (!swizzledMethod) {
        return;
    }

    method_exchangeImplementations(originalMethod, swizzledMethod);
    installedIMPs[className] = [NSValue valueWithPointer:implementation];
}

static void FLEXInstallWindowHiddenSetterHookOnClass(Class cls) {
    if (!cls) {
        return;
    }

    NSString *className = NSStringFromClass(cls);
    NSMutableDictionary<NSString *, NSValue *> *installedIMPs = FLEXInstalledWindowHiddenSetterIMPs();
    SEL originalSelector = @selector(setHidden:);
    Method originalMethod = class_getInstanceMethod(cls, originalSelector);
    if (!originalMethod) {
        return;
    }

    IMP currentIMP = method_getImplementation(originalMethod);
    if ([installedIMPs[className] pointerValue] == currentIMP) {
        return;
    }

    SEL swizzledSelector = [FLEXUtility swizzledSelectorForSelector:originalSelector];

    void (^setHiddenBlock)(UIWindow *, BOOL) = ^(UIWindow *window, BOOL hidden) {
        ((void(*)(id, SEL, BOOL))objc_msgSend)(window, swizzledSelector, hidden);

        if ([window isKindOfClass:FLEXWindow.class]) {
            if (hidden) {
                FLEXRestoreConstrainedAppWindowLevelsIfNeeded();
            } else {
                FLEXRaiseVisibleWindows();
            }
            return;
        }

        if (!hidden && !FLEXIsSystemInputWindow(window)) {
            FLEXRaiseVisibleWindows();
        }
    };

    IMP implementation = imp_implementationWithBlock(setHiddenBlock);
    const char *types = method_getTypeEncoding(originalMethod);
    class_addMethod(cls, swizzledSelector, implementation, types);

    Method swizzledMethod = class_getInstanceMethod(cls, swizzledSelector);
    if (!swizzledMethod) {
        return;
    }

    method_exchangeImplementations(originalMethod, swizzledMethod);
    installedIMPs[className] = [NSValue valueWithPointer:implementation];
}

static void FLEXInstallApplicationEventFiltersForCurrentApplication(void) {
    FLEXInstallApplicationEventFilterOnClass(UIApplication.class);

    Class appClass = UIApplication.sharedApplication.class;
    Class eventClass = FLEXClassImplementingSelector(appClass, @selector(sendEvent:));
    if (eventClass && eventClass != UIApplication.class) {
        FLEXInstallApplicationEventFilterOnClass(eventClass);
    }
}

static void FLEXInstallWindowEventFiltersForCurrentWindows(void) {
    FLEXInstallWindowEventFilterOnClass(UIWindow.class);
    FLEXInstallWindowLevelSetterHookOnClass(UIWindow.class);
    FLEXInstallWindowHiddenSetterHookOnClass(UIWindow.class);

    for (UIWindow *window in UIApplication.sharedApplication.windows) {
        if ([window isKindOfClass:FLEXWindow.class]) {
            continue;
        }

        Class eventClass = FLEXClassImplementingSelector(window.class, @selector(sendEvent:));
        if (eventClass && eventClass != UIWindow.class) {
            FLEXInstallWindowEventFilterOnClass(eventClass);
        }

        Class levelSetterClass = FLEXClassImplementingSelector(window.class, @selector(setWindowLevel:));
        if (levelSetterClass && levelSetterClass != UIWindow.class) {
            FLEXInstallWindowLevelSetterHookOnClass(levelSetterClass);
        }

        Class hiddenSetterClass = FLEXClassImplementingSelector(window.class, @selector(setHidden:));
        if (hiddenSetterClass && hiddenSetterClass != UIWindow.class) {
            FLEXInstallWindowHiddenSetterHookOnClass(hiddenSetterClass);
        }
    }
}

static void FLEXRefreshEventFiltersForActiveWindows(void) {
    static BOOL isRefreshing = NO;
    if (isRefreshing) {
        return;
    }

    isRefreshing = YES;
    FLEXInstallApplicationEventFiltersForCurrentApplication();
    FLEXInstallWindowEventFiltersForCurrentWindows();
    FLEXRaiseVisibleWindows();
    isRefreshing = NO;
}

@interface FLEXWindow ()

+ (void)installApplicationEventFilterIfNeeded;
- (void)flex_prepareForVisibility;
- (void)flex_updateWindowLevel;

@end

@implementation FLEXWindow

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        [self.class installApplicationEventFilterIfNeeded];
        [self flex_prepareForVisibility];
    }
    return self;
}

- (void)setHidden:(BOOL)hidden {
    if (!hidden) {
        [self flex_prepareForVisibility];
    }

    [super setHidden:hidden];

    if (!hidden) {
        [self flex_prepareForVisibility];
    } else {
        FLEXRestoreConstrainedAppWindowLevelsIfNeeded();
    }
}

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    return [self.eventDelegate shouldHandleTouchAtPoint:point];
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (![self.eventDelegate shouldHandleTouchAtPoint:point]) {
        return nil;
    }

    UIView *hitView = [super hitTest:point withEvent:event];
    if (hitView) {
        return hitView;
    }

    return self.rootViewController.view ?: self;
}

- (void)flex_prepareForVisibility {
    FLEXRefreshEventFiltersForActiveWindows();
    [self flex_updateWindowLevel];
}

- (void)flex_updateWindowLevel {
    self.windowLevel = FLEXPreferredWindowLevel();
}

- (BOOL)shouldAffectStatusBarAppearance {
    return [self isKeyWindow];
}

- (BOOL)canBecomeKeyWindow {
    return [self.eventDelegate canBecomeKeyWindow];
}

- (void)makeKeyWindow {
    _previousKeyWindow = FLEXUtility.appKeyWindow;
    [super makeKeyWindow];
}

- (void)resignKeyWindow {
    [super resignKeyWindow];
    _previousKeyWindow = nil;
}

+ (void)initialize {
    // This adds a method (superclass override) at runtime which gives us the status bar behavior we want.
    // The FLEX window is intended to be an overlay that generally doesn't affect the app underneath.
    // Most of the time, we want the app's main window(s) to be in control of status bar behavior.
    // Done at runtime with an obfuscated selector because it is private API. But you shouldn't ship this to the App Store anyways...
    NSString *canAffectSelectorString = [@[@"_can", @"Affect", @"Status", @"Bar", @"Appearance"] componentsJoinedByString:@""];
    SEL canAffectSelector = NSSelectorFromString(canAffectSelectorString);
    Method shouldAffectMethod = class_getInstanceMethod(self, @selector(shouldAffectStatusBarAppearance));
    IMP canAffectImplementation = method_getImplementation(shouldAffectMethod);
    class_addMethod(self, canAffectSelector, canAffectImplementation, method_getTypeEncoding(shouldAffectMethod));

    // One more...
    NSString *canBecomeKeySelectorString = [NSString stringWithFormat:@"_%@", NSStringFromSelector(@selector(canBecomeKeyWindow))];
    SEL canBecomeKeySelector = NSSelectorFromString(canBecomeKeySelectorString);
    Method canBecomeKeyMethod = class_getInstanceMethod(self, @selector(canBecomeKeyWindow));
    IMP canBecomeKeyImplementation = method_getImplementation(canBecomeKeyMethod);
    class_addMethod(self, canBecomeKeySelector, canBecomeKeyImplementation, method_getTypeEncoding(canBecomeKeyMethod));
}

+ (void)installApplicationEventFilterIfNeeded {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        FLEXRefreshEventFiltersForActiveWindows();
    });
}

@end
