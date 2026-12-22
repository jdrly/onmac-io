#include "mouse_macos.h"
#import <Foundation/Foundation.h>
#import <GameController/GameController.h>

static id connected, disconnected;

static void attach(GCMouse *mouse)
{
    mouse.mouseInput.mouseMovedHandler = ^(GCMouseInput *input, float right, float up) {
        IN_RawMotion(right, up);
    };
    IN_RawMouse(1);
}

static void detach(GCMouse *mouse)
{
    mouse.mouseInput.mouseMovedHandler = nil;
    IN_RawMouse(0);
}

void Mouse_Start(void)
{
    @autoreleasepool {
        NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
        connected = [center addObserverForName:GCMouseDidConnectNotification object:nil queue:nil
                                    usingBlock:^(NSNotification *note) { attach(note.object); }];
        disconnected = [center addObserverForName:GCMouseDidDisconnectNotification object:nil queue:nil
                                       usingBlock:^(NSNotification *note) { detach(note.object); }];
        for (GCMouse *mouse in [GCMouse mice])
            attach(mouse);
    }
}

void Mouse_Stop(void)
{
    if (!connected)
        return;
    @autoreleasepool {
        NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
        [center removeObserver:connected];
        [center removeObserver:disconnected];
        connected = disconnected = nil;
        for (GCMouse *mouse in [GCMouse mice])
            detach(mouse);
    }
}
