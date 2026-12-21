#include "quakedef.h"
#include <pwd.h>

struct passwd *getpwuid(uid_t uid)
{
    static struct passwd user;
    user.pw_dir = getenv("IW_TEST_PASSWD_HOME");
    return &user;
}

qboolean IW_ReadRGB(byte *buffer, int width, int height)
{
    memset(buffer, 127, (size_t)width * height * 3);
    return true;
}
