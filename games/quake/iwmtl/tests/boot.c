#include "start.h"

int main(int argc, char **argv)
{
    if (!start(argc, argv))
        return 1;
    qmodel_t *sprite = Mod_ForName("progs/fixture.spr", true);
    if (sprite->type != mod_sprite || sprite->numframes != 1)
        return 1;
    qmodel_t *model = Mod_ForName("progs/triangle.mdl", true);
    if (model->type != mod_alias || !model->meshvbo || !model->meshindexesvbo)
        return 1;
    Cbuf_Execute();
    iw_stats start = iw;
    Host_Frame(1.0 / 30);
    finish();
    printf("dummy sprite frames=%u batches=%u quads=%u live=%u errors=%u\n",
        iw.frames - start.frames, iw.batches - start.batches, iw.quads - start.quads, iw.live, iw.errors);
    return !(host_framecount == 1 && iw.frames == start.frames + 1 &&
        iw.batches > start.batches && IW_Finish() && !parms.errstate);
}
