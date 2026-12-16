/*
Copyright (C) 2026 QL on Mac contributors

This program is free software; you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation; either version 2 of the License, or
(at your option) any later version.
*/

#import <CoreVideo/CVBase.h>
#import <CoreVideo/CVReturn.h>
#include "q2m_local.h"

typedef struct __CVDisplayLink *CVDisplayLinkRef;
typedef CVReturn (*CVDisplayLinkOutputCallback)(CVDisplayLinkRef displayLink,
                                                const CVTimeStamp *inNow,
                                                const CVTimeStamp *inOutputTime,
                                                CVOptionFlags flagsIn,
                                                CVOptionFlags *flagsOut,
                                                void *displayLinkContext);

extern CVReturn CVDisplayLinkCreateWithCGDisplay(CGDirectDisplayID displayID, CVDisplayLinkRef *displayLinkOut);
extern CVReturn CVDisplayLinkSetOutputCallback(CVDisplayLinkRef displayLink, CVDisplayLinkOutputCallback callback, void *userInfo);
extern CVReturn CVDisplayLinkStart(CVDisplayLinkRef displayLink);
extern CVReturn CVDisplayLinkStop(CVDisplayLinkRef displayLink);
extern void CVDisplayLinkRelease(CVDisplayLinkRef displayLink);
extern double CVDisplayLinkGetActualOutputVideoRefreshPeriod(CVDisplayLinkRef displayLink);

#define Q2M_MARGIN_START 0.002
#define Q2M_MARGIN_MIN   0.0005
#define Q2M_MARGIN_MAX   0.008

static atomic_int g_q2m_active_presenter_threads = 0;

int q2m_present_active_thread_count(void)
{
    return atomic_load(&g_q2m_active_presenter_threads);
}

static FILE *s_trace_file = NULL;
static int s_trace_opened = 0;
static int s_trace_ever_opened = 0;
static int s_trace_closed = 0;
static char s_trace_last_path[1024];
static os_unfair_lock s_trace_lock = OS_UNFAIR_LOCK_INIT;

void q2m_trace_open(void)
{
    os_unfair_lock_lock(&s_trace_lock);
    s_trace_closed = 0;
    os_unfair_lock_unlock(&s_trace_lock);
}

void q2m_trace_line(const char *format, ...)
{
    va_list args;

    os_unfair_lock_lock(&s_trace_lock);
    if (s_trace_closed) {
        os_unfair_lock_unlock(&s_trace_lock);
        return;
    }
    if (!s_trace_opened) {
        const char *path = getenv("Q2M_FLIP_TRACE");
        s_trace_opened = 1;
        if (path && *path) {
            bool same = s_trace_ever_opened && strcmp(s_trace_last_path, path) == 0;
            const char *mode = same ? "a" : "w";
            s_trace_file = fopen(path, mode);
            if (s_trace_file) {
                s_trace_ever_opened = 1;
                snprintf(s_trace_last_path, sizeof(s_trace_last_path), "%s", path);
                setvbuf(s_trace_file, NULL, _IOFBF, 1 << 20);
            }
        }
    }
    if (s_trace_file) {
        va_start(args, format);
        vfprintf(s_trace_file, format, args);
        va_end(args);
    }
    os_unfair_lock_unlock(&s_trace_lock);
}

void q2m_trace_flush(void)
{
    os_unfair_lock_lock(&s_trace_lock);
    if (s_trace_file)
        fflush(s_trace_file);
    os_unfair_lock_unlock(&s_trace_lock);
}

void q2m_trace_close(void)
{
    os_unfair_lock_lock(&s_trace_lock);
    if (s_trace_file) {
        fflush(s_trace_file);
        fclose(s_trace_file);
        s_trace_file = NULL;
    }
    s_trace_opened = 0;
    s_trace_closed = 1;
    os_unfair_lock_unlock(&s_trace_lock);
}

static struct {
    os_unfair_lock   lock;
    double           vsync;
    double           period;
    CVDisplayLinkRef link;
} s_display_clock = { OS_UNFAIR_LOCK_INIT, 0.0, 0.0, NULL };

static CVReturn q2m_display_link_fired(CVDisplayLinkRef link, const CVTimeStamp *now,
                                       const CVTimeStamp *output, CVOptionFlags flagsIn,
                                       CVOptionFlags *flagsOut, void *context)
{
    static mach_timebase_info_data_t timebase;
    double period;
    double nowSec, outSec;

    (void)flagsIn;
    (void)flagsOut;
    (void)context;

    if (!timebase.denom)
        mach_timebase_info(&timebase);

    period = CVDisplayLinkGetActualOutputVideoRefreshPeriod(link);
    nowSec = (double)now->hostTime * (double)timebase.numer / (double)timebase.denom * 1e-9;
    outSec = (double)output->hostTime * (double)timebase.numer / (double)timebase.denom * 1e-9;

    q2m_trace_line("L %.6f %.6f %.6f\n", nowSec, outSec, period);

    os_unfair_lock_lock(&s_display_clock.lock);
    s_display_clock.vsync = outSec;
    if (period > 0.001 && period < 0.1)
        s_display_clock.period = period;
    os_unfair_lock_unlock(&s_display_clock.lock);
    return kCVReturnSuccess;
}

static void q2m_display_clock_start(void)
{
    CVDisplayLinkRef link = NULL;

    os_unfair_lock_lock(&s_display_clock.lock);
    if (s_display_clock.link) {
        os_unfair_lock_unlock(&s_display_clock.lock);
        return;
    }
    os_unfair_lock_unlock(&s_display_clock.lock);

    if (CVDisplayLinkCreateWithCGDisplay(CGMainDisplayID(), &link) != kCVReturnSuccess || !link)
        return;
    if (CVDisplayLinkSetOutputCallback(link, q2m_display_link_fired, NULL) != kCVReturnSuccess ||
        CVDisplayLinkStart(link) != kCVReturnSuccess) {
        CVDisplayLinkRelease(link);
        return;
    }

    os_unfair_lock_lock(&s_display_clock.lock);
    s_display_clock.link = link;
    os_unfair_lock_unlock(&s_display_clock.lock);
}

static void q2m_display_clock_stop(void)
{
    CVDisplayLinkRef link = NULL;

    os_unfair_lock_lock(&s_display_clock.lock);
    link = s_display_clock.link;
    s_display_clock.link = NULL;
    s_display_clock.vsync = 0.0;
    s_display_clock.period = 0.0;
    os_unfair_lock_unlock(&s_display_clock.lock);

    if (link) {
        CVDisplayLinkStop(link);
        CVDisplayLinkRelease(link);
    }
}

static bool q2m_display_vsync(double *vsync, double *period)
{
    os_unfair_lock_lock(&s_display_clock.lock);
    *vsync = s_display_clock.vsync;
    *period = s_display_clock.period;
    os_unfair_lock_unlock(&s_display_clock.lock);
    return *vsync > 0.0 && *period > 0.0;
}

static double q2m_display_refresh(void)
{
    CGDisplayModeRef mode = CGDisplayCopyDisplayMode(CGMainDisplayID());
    double rate = mode ? CGDisplayModeGetRefreshRate(mode) : 0.0;
    if (mode)
        CGDisplayModeRelease(mode);
    return (rate >= 24.0 && rate <= 500.0) ? (1.0 / rate) : (1.0 / 60.0);
}

static q2m_present_mode_t q2m_parse_present_mode(void)
{
    const char *value = getenv("Q2M_PRESENT");
    if (value && *value) {
        if (strcmp(value, "tear") == 0)
            return Q2M_PRESENT_TEAR;
        if (strcmp(value, "mailbox") == 0)
            return Q2M_PRESENT_MAILBOX;
        if (strcmp(value, "wait") == 0)
            return Q2M_PRESENT_WAIT;
        if (strcmp(value, "async") == 0)
            return Q2M_PRESENT_ASYNC;
    }
    return Q2M_PRESENT_ASYNC;
}

static double q2m_parse_fixed_lead(void)
{
    const char *value = getenv("Q2M_PRESENT_LEAD");
    double lead = value ? (atof(value) / 1000.0) : 0.0;
    if (lead < 0.0 || lead > 0.1)
        lead = 0.0;
    return lead;
}

static double q2m_present_lead(Q2mRuntime *m, double margin)
{
    if (m->fixedLead > 0.0)
        return m->fixedLead;
    return m->refresh + (margin > 0.0 ? margin : Q2M_MARGIN_START);
}

static void q2m_count_flip_locked(Q2mRuntime *m, char kind, double presented, double flipped,
                                  double target, uintptr_t drawableId, double returned)
{
    double vsync = 0.0, period = 0.0;
    double reported = CACurrentMediaTime();

    q2m_trace_line("F %c %.6f %.6f %.6f %.6f %lx %.6f\n",
                   kind, presented, flipped, reported, target,
                   (unsigned long)drawableId, returned);

    if (m->flipCount < Q2M_FLIP_SAMPLES) {
        m->flipDelay[m->flipCount] = (float)(flipped - presented);
        m->flipReport[m->flipCount] = (float)(reported - flipped);
        m->flipCount++;
    }
    if (q2m_display_vsync(&vsync, &period)) {
        double phase = fmod(flipped - vsync, period) / period;
        int bin;
        if (phase < 0.0)
            phase += 1.0;
        bin = (int)(phase * 10.0);
        if (bin < 0)
            bin = 0;
        else if (bin > 9)
            bin = 9;
        m->flipPhase[bin]++;
        m->phaseCos += cos(2.0 * M_PI * phase);
        m->phaseSin += sin(2.0 * M_PI * phase);
        m->phaseCount++;
    }
}

void q2m_present_record_gpu_time(Q2mRuntime *m, double gpuSec)
{
    if (!m || gpuSec <= 0.0)
        return;
    os_unfair_lock_lock(&m->statsLock);
    m->gpuSum += gpuSec;
    if (gpuSec > m->gpuWorst)
        m->gpuWorst = gpuSec;
    m->gpuCount++;
    if (m->gpuSampleCount < Q2M_FLIP_SAMPLES)
        m->gpuSamples[m->gpuSampleCount++] = (float)(gpuSec * 1000.0);
    os_unfair_lock_unlock(&m->statsLock);
}

void q2m_present_record_present_gpu_time(Q2mRuntime *m, double gpuSec)
{
    if (!m || gpuSec <= 0.0)
        return;
    os_unfair_lock_lock(&m->statsLock);
    m->presentGpuSum += gpuSec;
    if (gpuSec > m->presentGpuWorst)
        m->presentGpuWorst = gpuSec;
    m->presentGpuCount++;
    os_unfair_lock_unlock(&m->statsLock);
}

void q2m_present_record_submit_time(Q2mRuntime *m, double submitSec)
{
    if (!m || submitSec <= 0.0)
        return;
    os_unfair_lock_lock(&m->statsLock);
    m->submitSum += submitSec;
    m->submitCount++;
    if (m->submitSampleCount < Q2M_FLIP_SAMPLES)
        m->submitSamples[m->submitSampleCount++] = (float)(submitSec * 1000.0);
    os_unfair_lock_unlock(&m->statsLock);
}

void q2m_present_notify_offscreen_complete(Q2mRuntime *m, double swapped, uintptr_t texId)
{
    if (!m)
        return;
    double now = CACurrentMediaTime();
    if (now <= swapped)
        now = swapped + 1e-6;
    os_unfair_lock_lock(&m->statsLock);
    q2m_count_flip_locked(m, 't', swapped, now, 0.0, texId, 0.0);
    os_unfair_lock_unlock(&m->statsLock);
}

static int q2m_compare_floats(const void *a, const void *b)
{
    float x = *(const float *)a;
    float y = *(const float *)b;
    return (x < y) ? -1 : (x > y) ? 1 : 0;
}

void q2m_present_log_stats_if_due(Q2mRuntime *m, BOOL force)
{
    float gpuMs[Q2M_FLIP_SAMPLES];
    float frameMs[Q2M_FLIP_SAMPLES];
    float submitMs[Q2M_FLIP_SAMPLES];
    uint32_t gpuCount, gpuN, presentGpuCount, frameN, submitN, submitCount;
    double gpuSum, presentGpuSum, submitSum;
    uint64_t shown, dropped, frames;
    uint64_t winDraws, winShadowDraws, winTris, winSegments, winEncoders, winUploads;
    BOOL composited;

    if (!m || m->statsInterval == 0)
        return;
    if (!force && m->statsFrames < m->statsInterval)
        return;
    if (force && m->statsFrames == 0)
        return;

    double now = CACurrentMediaTime();
    frames = m->statsFrames;
    double elapsed = now - m->statsWindowStart;
    double fps = (elapsed > 1e-6) ? ((double)frames / elapsed) : 0.0;
    m->statsFrames = 0;
    m->statsWindowStart = now;

    winDraws = m->statsDraws;
    winShadowDraws = m->statsShadowDraws;
    winTris = m->statsTris;
    winSegments = m->statsSegments;
    winEncoders = m->statsEncoders;
    winUploads = m->statsUploads;
    m->statsDraws = m->statsShadowDraws = m->statsTris = m->statsSegments = m->statsEncoders = m->statsUploads = 0;

    q2m_trace_flush();

    os_unfair_lock_lock(&m->statsLock);
    shown = m->shown;
    dropped = m->dropped;
    composited = m->asyncComposited;
    m->shown = m->dropped = m->late = 0;
    gpuN = m->gpuSampleCount;
    if (gpuN > 0)
        memcpy(gpuMs, m->gpuSamples, gpuN * sizeof(float));
    frameN = m->frameSampleCount;
    if (frameN > 0)
        memcpy(frameMs, m->frameSamples, frameN * sizeof(float));
    submitN = m->submitSampleCount;
    if (submitN > 0)
        memcpy(submitMs, m->submitSamples, submitN * sizeof(float));
    gpuSum = m->gpuSum;
    gpuCount = m->gpuCount;
    presentGpuSum = m->presentGpuSum;
    presentGpuCount = m->presentGpuCount;
    submitSum = m->submitSum;
    submitCount = m->submitCount;
    m->gpuSum = m->gpuWorst = 0.0;
    m->gpuCount = m->gpuSampleCount = 0;
    m->presentGpuSum = m->presentGpuWorst = 0.0;
    m->presentGpuCount = 0;
    m->frameSampleCount = 0;
    m->submitSum = 0.0;
    m->submitCount = m->submitSampleCount = 0;
    m->flipCount = 0;
    m->phaseCount = 0;
    m->phaseCos = m->phaseSin = 0.0;
    memset(m->flipPhase, 0, sizeof(m->flipPhase));
    os_unfair_lock_unlock(&m->statsLock);

    double gpuAvgMs = gpuCount ? (gpuSum / (double)gpuCount * 1000.0) : 0.0;
    double presentGpuAvgMs = presentGpuCount ? (presentGpuSum / (double)presentGpuCount * 1000.0) : 0.0;
    double submitAvgMs = submitCount ? (submitSum / (double)submitCount * 1000.0) : 0.0;
    double gpuP99Ms = 0.0, frameP99Ms = 0.0, submitP99Ms = 0.0;

    if (gpuN > 0) {
        qsort(gpuMs, gpuN, sizeof(float), q2m_compare_floats);
        gpuP99Ms = (double)gpuMs[(uint32_t)((double)(gpuN - 1) * 0.99)];
    }
    if (frameN > 0) {
        qsort(frameMs, frameN, sizeof(float), q2m_compare_floats);
        frameP99Ms = (double)frameMs[(uint32_t)((double)(frameN - 1) * 0.99)];
    }
    if (submitN > 0) {
        qsort(submitMs, submitN, sizeof(float), q2m_compare_floats);
        submitP99Ms = (double)submitMs[(uint32_t)((double)(submitN - 1) * 0.99)];
    }

    uint64_t allocBytes = m->device ? (uint64_t)m->device.currentAllocatedSize : 0;

    q2m_logf(false,
             "q2m: stats fps=%.1f frame_p99=%.2fms gpu_avg=%.2fms gpu_p99=%.2fms "
             "submit_avg=%.2fms submit_p99=%.2fms present_gpu_avg=%.2fms "
             "shown=%llu dropped=%llu composited=%d draws=%llu shadow_draws=%llu tris=%llu "
             "segments=%llu encoders=%llu last_encoders=%llu last_render_encoders=%llu uploads=%llu "
             "world_vbo=%d lightmap_pages=%d lightmap_updates=%llu upload_after_use=%llu "
             "upload_after_use_lm=%llu upload_after_use_other=%llu ring_hw=%u "
             "pso=%u pso_after_frame1=%u invalid=%llu alloc=%llu tile_gamma=%llu bypass=%llu "
             "gamma_fallback=%llu bloom_passes=%u warp_frames=%llu\n",
             fps, frameP99Ms, gpuAvgMs, gpuP99Ms,
             submitAvgMs, submitP99Ms, presentGpuAvgMs,
             (unsigned long long)shown, (unsigned long long)dropped, composited ? 1 : 0,
             (unsigned long long)winDraws, (unsigned long long)winShadowDraws, (unsigned long long)winTris,
             (unsigned long long)winSegments, (unsigned long long)winEncoders,
             (unsigned long long)m->lastFrameEncoders, (unsigned long long)m->lastRenderEncoders,
             (unsigned long long)winUploads, m->worldVbo ? 1 : 0, m->lightmapPages,
             (unsigned long long)m->totalLightmapUpdates,
             (unsigned long long)m->totalUploadAfterUse,
             (unsigned long long)m->totalUploadAfterUseLm,
             (unsigned long long)m->totalUploadAfterUseOther,
             m->ringHighWater,
             m->psoCount, m->psoAfterFrame1, (unsigned long long)m->invalidCount,
             (unsigned long long)allocBytes,
             (unsigned long long)m->tileGammaFrames, (unsigned long long)m->tileGammaBypass,
             (unsigned long long)m->gammaFallbackFrames, m->lastBloomPasses,
             (unsigned long long)m->totalWarpFrames);
}

void q2m_stats_line(char *buf, size_t size)
{
    Q2mRuntime *m = g_q2m;
    if (!buf || size == 0)
        return;
    if (!m) {
        snprintf(buf, size, "q2m: stats uninitialized");
        return;
    }

    uint64_t allocBytes = m->device ? (uint64_t)m->device.currentAllocatedSize : 0;
    snprintf(buf, size,
             "q2m: stats frames=%llu draws=%llu shadow_draws=%llu tris=%llu segments=%llu encoders=%llu "
             "last_encoders=%llu last_render_encoders=%llu uploads=%llu world_vbo=%d lightmap_pages=%d "
             "lightmap_updates=%llu upload_after_use=%llu upload_after_use_lm=%llu upload_after_use_other=%llu "
             "ring_hw=%u pso=%u pso_after_frame1=%u invalid=%llu "
             "alloc=%llu tile_gamma=%llu bypass=%llu gamma_fallback=%llu bloom_passes=%u warp_frames=%llu threads=%d",
             (unsigned long long)m->framesRendered,
             (unsigned long long)m->totalDraws,
             (unsigned long long)m->totalShadowDraws,
             (unsigned long long)m->totalTris,
             (unsigned long long)m->totalSegments,
             (unsigned long long)m->totalEncoders,
             (unsigned long long)m->lastFrameEncoders,
             (unsigned long long)m->lastRenderEncoders,
             (unsigned long long)m->totalUploads,
             m->worldVbo ? 1 : 0,
             m->lightmapPages,
             (unsigned long long)m->totalLightmapUpdates,
             (unsigned long long)m->totalUploadAfterUse,
             (unsigned long long)m->totalUploadAfterUseLm,
             (unsigned long long)m->totalUploadAfterUseOther,
             m->ringHighWater,
             m->psoCount,
             m->psoAfterFrame1,
             (unsigned long long)m->invalidCount,
             (unsigned long long)allocBytes,
             (unsigned long long)m->tileGammaFrames,
             (unsigned long long)m->tileGammaBypass,
             (unsigned long long)m->gammaFallbackFrames,
             m->lastBloomPasses,
             (unsigned long long)m->totalWarpFrames,
             q2m_present_active_thread_count());
}

static void *q2m_async_presenter_main(void *arg)
{
    Q2mRuntime *m = (__bridge Q2mRuntime *)arg;
    uint64_t shownSeq = 0;

    atomic_fetch_add(&g_q2m_active_presenter_threads, 1);
    pthread_setname_np("q2m present");
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);

    for (;;) {
        @autoreleasepool {
            id<CAMetalDrawable> drawable;
            id<MTLCommandBuffer> cb;
            id<MTLBlitCommandEncoder> blit;
            id<MTLTexture> source;
            uint64_t seq;
            double asked, swapped;
            BOOL stop;
            uintptr_t texId;

            pthread_mutex_lock(&m->asyncLock);
            m->asyncBusy = NO;
            pthread_cond_broadcast(&m->asyncCond);
            while (!m->asyncStop && (m->asyncIdle || m->asyncSeq == shownSeq))
                pthread_cond_wait(&m->asyncCond, &m->asyncLock);
            stop = m->asyncStop;
            m->asyncBusy = !stop;
            pthread_mutex_unlock(&m->asyncLock);
            if (stop)
                break;

            if (m->displaySync != 0 && m->layer) {
                m->layer.displaySyncEnabled = NO;
                m->displaySync = 0;
            }

            if (m->oneOnItsWay) {
                for (int waited = 0; waited < 200; waited++) {
                    BOOL shouldWait;
                    BOOL stopping;

                    pthread_mutex_lock(&m->asyncLock);
                    stopping = m->asyncStop || m->asyncIdle;
                    pthread_mutex_unlock(&m->asyncLock);
                    if (stopping)
                        break;

                    os_unfair_lock_lock(&m->statsLock);
                    shouldWait = (m->asyncComposited && m->asyncOnWay > 0) ? YES : NO;
                    os_unfair_lock_unlock(&m->statsLock);
                    if (!shouldWait)
                        break;
                    usleep(500);
                }
            }

            asked = CACurrentMediaTime();
            drawable = m->layer ? [m->layer nextDrawable] : nil;
            q2m_trace_line("N %.6f %.3f\n", asked, (CACurrentMediaTime() - asked) * 1000.0);
            if (!drawable)
                continue;

            pthread_mutex_lock(&m->asyncLock);
            source = m->asyncPresentTex;
            seq = m->asyncSeq;
            swapped = m->asyncSwapTime;

            if (m->asyncStop || m->asyncIdle || seq == shownSeq || !source ||
                drawable.texture.width != source.width ||
                drawable.texture.height != source.height ||
                !(cb = [m->queue commandBuffer])) {
                if (!m->asyncStop && !m->asyncIdle && seq != shownSeq)
                    shownSeq = seq;
                pthread_mutex_unlock(&m->asyncLock);
                continue;
            }

            cb.label = @"q2m.present.async";
            blit = [cb blitCommandEncoder];
            if (!blit) {
                pthread_mutex_unlock(&m->asyncLock);
                continue;
            }
            [blit copyFromTexture:source
                      sourceSlice:0
                      sourceLevel:0
                     sourceOrigin:MTLOriginMake(0, 0, 0)
                       sourceSize:MTLSizeMake(source.width, source.height, 1)
                        toTexture:drawable.texture
                 destinationSlice:0
                 destinationLevel:0
                destinationOrigin:MTLOriginMake(0, 0, 0)];
            [blit endEncoding];

            texId = (uintptr_t)(__bridge void *)drawable.texture;
            __weak Q2mRuntime *weakM = m;
            [cb addCompletedHandler:^(id<MTLCommandBuffer> completed) {
                Q2mRuntime *live = weakM;
                double gpu = completed.GPUEndTime - completed.GPUStartTime;
                if (live && gpu > 0.0)
                    q2m_present_record_present_gpu_time(live, gpu);
            }];
            [drawable addPresentedHandler:^(id<MTLDrawable> flipped) {
                Q2mRuntime *live = weakM;
                if (!live)
                    return;
                os_unfair_lock_lock(&live->statsLock);
                if (live->asyncOnWay > 0)
                    live->asyncOnWay--;
                if (flipped.presentedTime > 0.0) {
                    double took = flipped.presentedTime - swapped;
                    live->lastVblank = flipped.presentedTime;
                    q2m_count_flip_locked(live, 't', swapped, flipped.presentedTime, 0.0, texId, 0.0);
                    if (took > 0.015) {
                        live->asyncFastFlips = 0;
                        if (++live->asyncSlowFlips >= 3 && !live->asyncComposited) {
                            live->asyncComposited = YES;
                            q2m_trace_line("C 1 %.6f\n", flipped.presentedTime);
                        }
                    } else if (took < 0.010) {
                        live->asyncSlowFlips = 0;
                        if (++live->asyncFastFlips >= 12 && live->asyncComposited) {
                            live->asyncComposited = NO;
                            q2m_trace_line("C 0 %.6f\n", flipped.presentedTime);
                        }
                    }
                }
                os_unfair_lock_unlock(&live->statsLock);
            }];

            os_unfair_lock_lock(&m->statsLock);
            m->asyncOnWay++;
            os_unfair_lock_unlock(&m->statsLock);

            m->lastPresentCB = cb;
            [cb presentDrawable:drawable];
            [cb commit];
            pthread_mutex_unlock(&m->asyncLock);

            os_unfair_lock_lock(&m->statsLock);
            m->shown++;
            if (seq > shownSeq + 1)
                m->dropped += (seq - shownSeq - 1);
            os_unfair_lock_unlock(&m->statsLock);
            shownSeq = seq;
        }
    }

    atomic_fetch_sub(&g_q2m_active_presenter_threads, 1);
    return NULL;
}

void q2m_present_pause(Q2mRuntime *m)
{
    if (!m)
        return;
    pthread_mutex_lock(&m->asyncLock);
    m->asyncPresentTex = nil;
    if (m->asyncStarted && !m->asyncIdle) {
        m->asyncIdle = YES;
        pthread_cond_broadcast(&m->asyncCond);
        while (m->asyncBusy)
            pthread_cond_wait(&m->asyncCond, &m->asyncLock);
    }
    pthread_mutex_unlock(&m->asyncLock);
}

void q2m_present_resume(Q2mRuntime *m)
{
    if (!m)
        return;
    pthread_mutex_lock(&m->asyncLock);
    if (!m->asyncStop) {
        m->asyncIdle = NO;
        pthread_cond_broadcast(&m->asyncCond);
    }
    pthread_mutex_unlock(&m->asyncLock);
}

static bool q2m_frame_is_shown(Q2mRuntime *m, int interval, double now)
{
    q2m_present_mode_t mode = m->presentMode;
    int inFlight;
    double lastVblank, margin, lead, next;

    if (interval > 0 || mode == Q2M_PRESENT_WAIT)
        return true;

    os_unfair_lock_lock(&m->statsLock);
    inFlight = m->inFlight;
    lastVblank = m->lastVblank;
    margin = m->margin;
    os_unfair_lock_unlock(&m->statsLock);

    if (inFlight >= (mode == Q2M_PRESENT_TEAR ? 3 : 2)) {
        if (now - m->lastPresent < m->refresh * 2.0)
            return false;
        os_unfair_lock_lock(&m->statsLock);
        m->inFlight = 0;
        os_unfair_lock_unlock(&m->statsLock);
    }
    if (mode == Q2M_PRESENT_TEAR)
        return true;

    lead = q2m_present_lead(m, margin);
    if (lastVblank <= 0.0 || now - lastVblank > 1.0)
        return (now - m->lastPresent) >= (m->refresh * 0.95);

    next = lastVblank + ceil((now + lead - lastVblank) / m->refresh) * m->refresh;
    if (next - m->targetVblank < m->refresh * 0.5)
        return false;
    if (m->frameTime > 0.0 && now + m->frameTime <= next - lead)
        return false;
    m->targetVblank = next;
    return true;
}

static bool q2m_present_direct(Q2mRuntime *m, uint32_t slot, int interval, double now)
{
    double lastVblank;
    os_unfair_lock_lock(&m->statsLock);
    lastVblank = m->lastVblank;
    os_unfair_lock_unlock(&m->statsLock);

    bool sync = (interval > 0 || m->presentMode == Q2M_PRESENT_MAILBOX);
    bool aimed = (interval == 0 && m->presentMode == Q2M_PRESENT_MAILBOX &&
                  lastVblank > 0.0 && m->fixedLead <= 0.0);
    double target = m->targetVblank;
    double refresh = m->refresh;
    id<MTLTexture> source = (slot < Q2M_FRAME_SLOTS)
        ? (m->slotPresentTex[slot] ? m->slotPresentTex[slot] : m->frameColor[slot])
        : nil;

    if (!m->layer || !source)
        return false;

    if (m->displaySync != (int)sync) {
        m->layer.displaySyncEnabled = sync ? YES : NO;
        m->displaySync = (int)sync;
    }

    double asked = CACurrentMediaTime();
    id<CAMetalDrawable> drawable = [m->layer nextDrawable];
    q2m_trace_line("W %.6f %.3f\n", now, (CACurrentMediaTime() - asked) * 1000.0);
    if (!drawable)
        return false;
    if (drawable.texture.width != source.width || drawable.texture.height != source.height)
        return false;

    id<MTLCommandBuffer> cb = [m->queue commandBuffer];
    if (!cb)
        return false;
    cb.label = @"q2m.present.sync";

    id<MTLBlitCommandEncoder> blit = [cb blitCommandEncoder];
    if (!blit)
        return false;
    [blit copyFromTexture:source
              sourceSlice:0
              sourceLevel:0
             sourceOrigin:MTLOriginMake(0, 0, 0)
               sourceSize:MTLSizeMake(source.width, source.height, 1)
                toTexture:drawable.texture
         destinationSlice:0
         destinationLevel:0
        destinationOrigin:MTLOriginMake(0, 0, 0)];
    [blit endEncoding];

    os_unfair_lock_lock(&m->statsLock);
    m->inFlight++;
    os_unfair_lock_unlock(&m->statsLock);

    uintptr_t texId = (uintptr_t)(__bridge void *)drawable.texture;
    __weak Q2mRuntime *weakM = m;
    [cb addCompletedHandler:^(id<MTLCommandBuffer> completed) {
        Q2mRuntime *live = weakM;
        double gpu = completed.GPUEndTime - completed.GPUStartTime;
        if (live && gpu > 0.0)
            q2m_present_record_present_gpu_time(live, gpu);
    }];
    [drawable addPresentedHandler:^(id<MTLDrawable> flipped) {
        Q2mRuntime *live = weakM;
        if (!live)
            return;
        os_unfair_lock_lock(&live->statsLock);
        if (live->inFlight > 0)
            live->inFlight--;
        if (flipped.presentedTime > 0.0) {
            live->lastVblank = flipped.presentedTime;
            q2m_count_flip_locked(live, sync ? 's' : 't', now, flipped.presentedTime, 0.0, texId, 0.0);
            if (aimed) {
                double margin = live->margin > 0.0 ? live->margin : Q2M_MARGIN_START;
                if (flipped.presentedTime - target > refresh * 0.5) {
                    live->late++;
                    margin += 0.0005;
                } else {
                    margin -= 0.00001;
                }
                live->margin = margin < Q2M_MARGIN_MIN ? Q2M_MARGIN_MIN
                             : margin > Q2M_MARGIN_MAX ? Q2M_MARGIN_MAX
                                                       : margin;
            }
        }
        os_unfair_lock_unlock(&live->statsLock);
    }];

    pthread_mutex_lock(&m->asyncLock);
    m->lastPresentCB = cb;
    [cb presentDrawable:drawable];
    [cb commit];
    pthread_mutex_unlock(&m->asyncLock);

    m->lastPresent = now;
    return true;
}

void q2m_present_start(Q2mRuntime *m)
{
    if (!m)
        return;

    q2m_trace_open();

    const char *oneEnv = getenv("Q2M_ONE_ON_ITS_WAY");
    const char *statsEnv = getenv("Q2M_STATS");

    m->presentMode = q2m_parse_present_mode();
    m->fixedLead = q2m_parse_fixed_lead();
    m->oneOnItsWay = (oneEnv && *oneEnv) ? (oneEnv[0] != '0') : YES;
    m->refresh = q2m_display_refresh();
    m->statsInterval = (statsEnv && *statsEnv && atoi(statsEnv) > 0) ? (uint64_t)atoi(statsEnv) : 0;
    m->statsFrames = 0;
    m->statsWindowStart = CACurrentMediaTime();

    if (!m->offscreen && m->layer)
        q2m_display_clock_start();
}

void q2m_present_stop(Q2mRuntime *m)
{
    if (!m)
        return;

    pthread_mutex_lock(&m->asyncLock);
    BOOL started = m->asyncStarted;
    pthread_t tid = m->asyncThread;
    m->asyncStop = YES;
    m->asyncIdle = YES;
    m->asyncPresentTex = nil;
    pthread_cond_broadcast(&m->asyncCond);
    pthread_mutex_unlock(&m->asyncLock);

    if (started) {
        pthread_join(tid, NULL);
        pthread_mutex_lock(&m->asyncLock);
        m->asyncStarted = NO;
        pthread_mutex_unlock(&m->asyncLock);
    }

    q2m_display_clock_stop();
}

void q2m_present_frame(Q2mRuntime *m, uint32_t slot, double submitTime)
{
    if (!m)
        return;

    @autoreleasepool {
        double now = CACurrentMediaTime();
        int interval = m->swapInterval > 0 ? m->swapInterval : 0;
        double swapTime = ((m->offscreen || !m->layer) && submitTime > 0.0) ? submitTime : now;

        q2m_trace_line("S %.6f %d %d\n", swapTime, interval, (int)m->presentMode);

        if (m->lastSwap > 0.0) {
            double dt = now - m->lastSwap;
            if (dt > 0.0 && dt < 0.1)
                m->frameTime = (m->frameTime > 0.0) ? (m->frameTime * 0.9 + dt * 0.1) : dt;
            if (dt > 0.0 && dt < 1.0) {
                os_unfair_lock_lock(&m->statsLock);
                if (m->frameSampleCount < Q2M_FLIP_SAMPLES)
                    m->frameSamples[m->frameSampleCount++] = (float)(dt * 1000.0);
                os_unfair_lock_unlock(&m->statsLock);
            }
        }
        m->lastSwap = now;

        if (!m->offscreen && m->layer) {
            BOOL useAsync = (interval == 0 && m->presentMode == Q2M_PRESENT_ASYNC) ? YES : NO;

            if (useAsync) {
                BOOL asyncOk = YES;
                pthread_mutex_lock(&m->asyncLock);
                m->asyncPresentTex = (slot < Q2M_FRAME_SLOTS)
                    ? (m->slotPresentTex[slot] ? m->slotPresentTex[slot] : m->frameColor[slot])
                    : nil;
                m->asyncSwapTime = now;
                m->asyncSeq++;
                m->asyncIdle = NO;
                if (!m->asyncStarted) {
                    if (pthread_create(&m->asyncThread, NULL, q2m_async_presenter_main, (__bridge void *)m) == 0) {
                        m->asyncStarted = YES;
                    } else {
                        q2m_logf(true, "q2m: failed to spawn async presenter thread; falling back to tear mode\n");
                        m->presentMode = Q2M_PRESENT_TEAR;
                        m->asyncIdle = YES;
                        asyncOk = NO;
                    }
                }
                if (asyncOk)
                    pthread_cond_broadcast(&m->asyncCond);
                pthread_mutex_unlock(&m->asyncLock);

                if (!asyncOk)
                    useAsync = NO;
            }
            if (!useAsync) {
                q2m_present_pause(m);
                if (q2m_frame_is_shown(m, interval, now) && q2m_present_direct(m, slot, interval, now)) {
                    os_unfair_lock_lock(&m->statsLock);
                    m->shown++;
                    os_unfair_lock_unlock(&m->statsLock);
                } else {
                    os_unfair_lock_lock(&m->statsLock);
                    m->dropped++;
                    os_unfair_lock_unlock(&m->statsLock);
                }
            }
        } else {
            os_unfair_lock_lock(&m->statsLock);
            m->shown++;
            os_unfair_lock_unlock(&m->statsLock);
        }

        m->statsFrames++;
        q2m_present_log_stats_if_due(m, NO);
    }
}
