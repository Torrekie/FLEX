//
//  FLEXingBridge.m
//  FLEX
//
//  Runtime bridge expected by NSExceptional/FLEXing's dlopen path.
//

#import <Foundation/Foundation.h>

#import "FLEXManager.h"
#import "../ExplorerInterface/FLEXWindow.h"

id FLXGetManager(void) {
    return [FLEXManager sharedManager];
}

SEL FLXRevealSEL(void) {
    return @selector(showExplorer);
}

Class FLXWindowClass(void) {
    return [FLEXWindow class];
}
