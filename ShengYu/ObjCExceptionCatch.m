#import "ObjCExceptionCatch.h"

@implementation ObjCExceptionCatch

+ (BOOL)tryBlock:(void (^)(void))block error:(NSError **)error {
    @try {
        if (block) block();
        return YES;
    } @catch (NSException *exception) {
        if (error) {
            *error = [NSError errorWithDomain:@"ObjCExceptionCatch"
                                        code:1
                                    userInfo:@{NSLocalizedDescriptionKey: exception.reason ?: @"unknown"}];
        }
        return NO;
    }
}

@end
