#include "input.h"
#import <Foundation/Foundation.h>
#import <GameController/GameController.h>

@interface Pointer : NSObject
@property(nonatomic, copy) void (^mouseMovedHandler)(id input, float right, float up);
- (id)mouseInput;
@end

@implementation Pointer
- (id)mouseInput
{
    return self;
}
@end

static Pointer *pointer;

void plug(void)
{
    pointer = [Pointer new];
    [[NSNotificationCenter defaultCenter] postNotificationName:GCMouseDidConnectNotification object:pointer];
}

void unplug(void)
{
    [[NSNotificationCenter defaultCenter] postNotificationName:GCMouseDidDisconnectNotification object:pointer];
}

void slide(float right, float up)
{
    if (pointer.mouseMovedHandler)
        pointer.mouseMovedHandler(pointer, right, up);
}

qboolean listening(void) { return pointer.mouseMovedHandler != nil; }

qboolean stopped(void)
{
    plug();
    return !listening();
}
