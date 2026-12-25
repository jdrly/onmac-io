#include "start.h"
#include "bgmusic.h"

enum { WINDOW = 8192 };

static float heard[WINDOW];

static double capture(void)
{
    double energy = 0;
    int mask = shm->samples / shm->channels - 1;
    SDL_LockAudio();
    const short *output = (const short *)shm->buffer;
    for (int i = 0; i < WINDOW; ++i) {
        double window = 0.5 - 0.5 * cos(2 * M_PI * i / WINDOW);
        heard[i] = window * output[((paintedtime - WINDOW + i) & mask) * shm->channels] / 32768.0;
        energy += heard[i] * heard[i];
    }
    SDL_UnlockAudio();
    return energy;
}

static double share(double hz, double energy)
{
    double power = 0;
    int center = lround(hz * WINDOW / shm->speed);
    for (int bin = center - 9; bin <= center + 9; ++bin) {
        double re = 0, im = 0;
        for (int i = 0; i < WINDOW; ++i) {
            double angle = 2 * M_PI * bin * i / WINDOW;
            re += heard[i] * cos(angle);
            im += heard[i] * sin(angle);
        }
        power += re * re + im * im;
    }
    return 2 * power / (WINDOW * energy);
}

static void play(int ms)
{
    for (int elapsed = 0; elapsed < ms; elapsed += 5) {
        SDL_PauseAudio(1);
        shm->samplepos = (shm->samplepos + shm->speed / 200 * shm->channels) % shm->samples;
        Host_Frame(0.01);
    }
}

static qboolean idle(void)
{
    for (int i = NUM_AMBIENTS; i < total_channels; ++i)
        if (snd_channels[i].sfx)
            return false;
    return !s_rawend && capture() == 0;
}

static qboolean hears(const char *tones)
{
    double energy = capture(), total = 0;
    int count = 0;
    char *next;
    if (energy < 1)
        return false;
    for (double hz = strtod(tones, &next); next != tones; hz = strtod(tones, &next)) {
        double part = share(hz, energy);
        if (part < 0.05)
            return false;
        total += part;
        count++;
        tones = next;
    }
    return count && total > 0.9;
}

static qboolean settle(const char *step)
{
    for (int tries = 0; tries < 60; ++tries) {
        play(50);
        if (!strncmp(step, "hear ", 5) ? hears(step + 5) : idle())
            return true;
    }
    return false;
}

int main(int argc, char **argv)
{
    char step[256];
    if (!start(argc, argv) || !shm || strcmp(SDL_GetCurrentAudioDriver(), "dummy") || shm->samplebits != 16)
        return 1;
    while (fgets(step, sizeof(step), stdin)) {
        step[strcspn(step, "\n")] = 0;
        if (*step == '>') {
            Cbuf_AddText(va("%s\n", step + 1));
            Cbuf_Execute();
        } else if (!strncmp(step, "track ", 6)) {
            BGM_PlayCDtrack(atoi(step + 6), true);
        } else if (!strncmp(step, "wait ", 5)) {
            play(atoi(step + 5));
        } else if (!settle(step)) {
            printf("FAILED: %s\n", step);
            return 1;
        }
    }
    finish();
    puts("every audio step passed");
    return 0;
}
