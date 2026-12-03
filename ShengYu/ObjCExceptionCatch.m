#import "ObjCExceptionCatch.h"

@implementation ObjCExceptionCatch

+ (BOOL)tryBlock:(void (^)(void))block {
    @try {
        if (block) block();
        return YES;
    } @catch (NSException *exception) {
        // 吞掉异常：音频引擎异常时静默降级，绝不崩溃。
        (void)exception;
        return NO;
    }
}

@end
