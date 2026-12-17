#import "XCTestObservationCenter+CurrentTestCaseTracker.h"
@import Nimble_Snapshots;

@implementation XCTestObservationCenter (CurrentTestCaseTracker)

+ (void)load {
    [[self sharedTestObservationCenter] addTestObserver:[CurrentTestCaseTracker sharedInstance]];
}

@end
