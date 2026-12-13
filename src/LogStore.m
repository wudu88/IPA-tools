#import "LogStore.h"

NSString *const LogStoreDidChangeNotification = @"LogStoreDidChangeNotification";

static NSMutableArray<NSString *> *gLines;

@implementation LogStore

+ (NSMutableArray<NSString *> *)lines {
    static dispatch_once_t once;
    dispatch_once(&once, ^{ gLines = [NSMutableArray array]; });
    return gLines;
}

+ (void)append:(NSString *)line {
    if (!line.length) return;
    static NSDateFormatter *fmt;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        fmt = [[NSDateFormatter alloc] init];
        fmt.dateFormat = @"HH:mm:ss";
    });
    NSString *stamped = [NSString stringWithFormat:@"[%@] %@", [fmt stringFromDate:[NSDate date]], line];
    @synchronized (self) {
        NSMutableArray *lines = [self lines];
        [lines addObject:stamped];
        if (lines.count > 800) [lines removeObjectsInRange:NSMakeRange(0, lines.count - 800)];
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:LogStoreDidChangeNotification object:nil];
    });
}

+ (NSString *)fullText {
    @synchronized (self) {
        return [[self lines] componentsJoinedByString:@"\n"];
    }
}

+ (NSUInteger)lineCount {
    @synchronized (self) {
        return [self lines].count;
    }
}

+ (void)clear {
    @synchronized (self) {
        [[self lines] removeAllObjects];
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:LogStoreDidChangeNotification object:nil];
    });
}

@end
