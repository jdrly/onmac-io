#include "start.h"

static const filelist_item_t *find(const char *name)
{
    const filelist_item_t *item = modlist;
    while (item && strcmp(item->name, name))
        item = item->next;
    return item;
}

static void frame(void)
{
    Host_Frame(0.01);
    SDL_Delay(5);
}

int main(int argc, char **argv)
{
    char step[256];
    if (!start(argc, argv))
        return 1;
    while (fgets(step, sizeof(step), stdin)) {
        step[strcspn(step, "\n")] = 0;
        char *name = strchr(step, ' ');
        if (*step == '>') {
            Cbuf_AddText(va("%s\n", step + 1));
            Cbuf_Execute();
        } else if (!name) {
            for (int i = 0; i < 100; ++i)
                frame();
            for (const filelist_item_t *item = modlist; item; item = item->next)
                printf("addon %s %d\n", item->name, Modlist_GetStatus(item));
        } else {
            const filelist_item_t *item;
            Uint32 end = SDL_GetTicks() + 10000;
            name++;
            while (!(item = find(name)) && !SDL_TICKS_PASSED(SDL_GetTicks(), end))
                frame();
            if (!item)
                return 1;
            if (!strncmp(step, "browse ", 7)) {
                Cbuf_AddText("menu_mods\n");
                Cbuf_Execute();
                for (const char *c = name; *c; ++c)
                    M_Charinput(*c);
                for (int i = 0; i < 2; ++i) {
                    frame();
                    M_Keydown(K_ENTER, false);
                }
                if (!Modlist_IsInstalling())
                    return 1;
            } else if (!Modlist_StartInstalling(item)) {
                return 1;
            }
            if (strncmp(step, "start ", 6))
                while (Modlist_IsInstalling() && !SDL_TICKS_PASSED(SDL_GetTicks(), end))
                    frame();
            else
                while (Modlist_GetDownloadProgress(item) <= 0 && !SDL_TICKS_PASSED(SDL_GetTicks(), end))
                    frame();
            printf("status %s %d\n", name, Modlist_GetStatus(item));
        }
    }
    finish();
    puts("clean exit");
    return 0;
}
