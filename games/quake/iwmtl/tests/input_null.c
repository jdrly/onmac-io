#include "input.h"
#include "../mouse_macos.h"

static qboolean plugged;

void plug(void) { IN_RawMouse(plugged = true); }
void unplug(void) { IN_RawMouse(plugged = false); }
void slide(float right, float up) { IN_RawMotion(right, up); }
qboolean listening(void) { return plugged; }
qboolean stopped(void) { return true; }
