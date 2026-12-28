/*
 * mtl_present.m - Hardware DMA blit-only async presentation engine, CVDisplayLink clock,
 * Q1M_STATS telemetry, and Q1M_FLIP_TRACE (glmt/tools/flipread.py compatible).
 * Provenance: forked from renderermtl/mtl_present.m at commit 68ba090.
 * License: LGPL-2.1-or-later (combined into ezQuake under GPL-2.0-or-later).
 */

#import <CoreVideo/CVBase.h>
#import <CoreVideo/CVReturn.h>
#import <AppKit/NSView.h>
#import <AppKit/NSWindow.h>
#import <AppKit/NSScreen.h>
#include "mtl_local.h"

typedef struct __CVDisplayLink *CVDisplayLinkRef;
typedef CVReturn (*CVDisplayLinkOutputCallback)(
	CVDisplayLinkRef displayLink,
	const CVTimeStamp *inNow,
	const CVTimeStamp *inOutputTime,
	CVOptionFlags flagsIn,
	CVOptionFlags *flagsOut,
	void *displayLinkContext);

extern CVReturn CVDisplayLinkCreateWithCGDisplay(CGDirectDisplayID displayID, CVDisplayLinkRef *displayLinkOut);
extern CVReturn CVDisplayLinkSetOutputCallback(CVDisplayLinkRef displayLink, CVDisplayLinkOutputCallback callback, void *userInfo);
extern CVReturn CVDisplayLinkStart(CVDisplayLinkRef displayLink);
extern CVReturn CVDisplayLinkStop(CVDisplayLinkRef displayLink);
extern void     CVDisplayLinkRelease(CVDisplayLinkRef displayLink);
extern double   CVDisplayLinkGetActualOutputVideoRefreshPeriod(CVDisplayLinkRef displayLink);

#define Q1M_MARGIN_START 0.002
#define Q1M_MARGIN_MIN   0.0005
#define Q1M_MARGIN_MAX   0.008

static atomic_int g_q1m_active_presenter_threads = 0;

int q1m_present_active_thread_count(void)
{
	return atomic_load(&g_q1m_active_presenter_threads);
}

static FILE          *s_trace_file = NULL;
static int            s_trace_enabled = 0;
static int            s_trace_opened = 0;
static int            s_trace_ever_opened = 0;
static os_unfair_lock s_trace_lock = OS_UNFAIR_LOCK_INIT;

static void q1m_trace_enable(void)
{
	os_unfair_lock_lock(&s_trace_lock);
	s_trace_enabled = 1;
	os_unfair_lock_unlock(&s_trace_lock);
}

void q1m_trace_line(const char *format, ...)
{
	va_list args;

	os_unfair_lock_lock(&s_trace_lock);
	if (!s_trace_enabled) {
		os_unfair_lock_unlock(&s_trace_lock);
		return;
	}
	if (!s_trace_opened) {
		const char *path = getenv("Q1M_FLIP_TRACE");
		s_trace_opened = 1;
		if (path && *path) {
			const char *mode = s_trace_ever_opened ? "a" : "w";
			s_trace_file = fopen(path, mode);
			if (s_trace_file) {
				s_trace_ever_opened = 1;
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

void q1m_trace_flush(void)
{
	os_unfair_lock_lock(&s_trace_lock);
	if (s_trace_file) {
		fflush(s_trace_file);
	}
	os_unfair_lock_unlock(&s_trace_lock);
}

void q1m_trace_close(void)
{
	os_unfair_lock_lock(&s_trace_lock);
	s_trace_enabled = 0;
	if (s_trace_file) {
		fflush(s_trace_file);
		fclose(s_trace_file);
		s_trace_file = NULL;
	}
	s_trace_opened = 0;
	os_unfair_lock_unlock(&s_trace_lock);
}

static struct {
	os_unfair_lock   lock;
	double           vsync;
	double           period;
	CVDisplayLinkRef link;
} s_display_clock = { OS_UNFAIR_LOCK_INIT, 0.0, 0.0, NULL };

static CVReturn q1m_display_link_fired(CVDisplayLinkRef link, const CVTimeStamp *now,
                                       const CVTimeStamp *output, CVOptionFlags flagsIn,
                                       CVOptionFlags *flagsOut, void *context)
{
	static mach_timebase_info_data_t timebase;
	double period;
	double nowSec, outSec;

	(void)flagsIn;
	(void)flagsOut;
	(void)context;

	if (!timebase.denom) {
		mach_timebase_info(&timebase);
	}
	period = CVDisplayLinkGetActualOutputVideoRefreshPeriod(link);
	nowSec = (double)now->hostTime * (double)timebase.numer / (double)timebase.denom * 1e-9;
	outSec = (double)output->hostTime * (double)timebase.numer / (double)timebase.denom * 1e-9;

	q1m_trace_line("L %.6f %.6f %.6f\n", nowSec, outSec, period);

	os_unfair_lock_lock(&s_display_clock.lock);
	s_display_clock.vsync = outSec;
	if (period > 0.001 && period < 0.1) {
		s_display_clock.period = period;
	}
	os_unfair_lock_unlock(&s_display_clock.lock);
	return kCVReturnSuccess;
}

static void q1m_display_clock_start(CGDirectDisplayID display)
{
	CVDisplayLinkRef link = NULL;

	os_unfair_lock_lock(&s_display_clock.lock);
	if (s_display_clock.link) {
		os_unfair_lock_unlock(&s_display_clock.lock);
		return;
	}
	os_unfair_lock_unlock(&s_display_clock.lock);

	if (CVDisplayLinkCreateWithCGDisplay(display, &link) != kCVReturnSuccess || !link) {
		return;
	}
	if (CVDisplayLinkSetOutputCallback(link, q1m_display_link_fired, NULL) != kCVReturnSuccess ||
	    CVDisplayLinkStart(link) != kCVReturnSuccess) {
		CVDisplayLinkRelease(link);
		return;
	}

	os_unfair_lock_lock(&s_display_clock.lock);
	s_display_clock.link = link;
	os_unfair_lock_unlock(&s_display_clock.lock);
}

static void q1m_display_clock_stop(void)
{
	CVDisplayLinkRef link = NULL;

	os_unfair_lock_lock(&s_display_clock.lock);
	link = s_display_clock.link;
	s_display_clock.link = NULL;
	os_unfair_lock_unlock(&s_display_clock.lock);

	if (link) {
		CVDisplayLinkStop(link);
		CVDisplayLinkRelease(link);
	}

	os_unfair_lock_lock(&s_display_clock.lock);
	s_display_clock.vsync = 0.0;
	s_display_clock.period = 0.0;
	os_unfair_lock_unlock(&s_display_clock.lock);
}

static bool q1m_display_vsync(double *vsync, double *period)
{
	os_unfair_lock_lock(&s_display_clock.lock);
	*vsync = s_display_clock.vsync;
	*period = s_display_clock.period;
	os_unfair_lock_unlock(&s_display_clock.lock);
	return *vsync > 0.0 && *period > 0.0;
}

static double q1m_display_refresh(CGDirectDisplayID display)
{
	CGDisplayModeRef mode = CGDisplayCopyDisplayMode(display);
	double rate = mode ? CGDisplayModeGetRefreshRate(mode) : 0.0;

	if (mode) {
		CGDisplayModeRelease(mode);
	}
	return (rate >= 24.0 && rate <= 500.0) ? (1.0 / rate) : (1.0 / 60.0);
}

static void q1m_sync_display(Q1MRuntime *m, double now)
{
	if (m->displayID && now - m->lastDisplayCheck < 1.0) {
		return;
	}
	m->lastDisplayCheck = now;
	CGDirectDisplayID display = kCGNullDirectDisplay;
	for (CALayer *layer = m->layer; layer && !display; layer = layer.superlayer) {
		id delegate = layer.delegate;
		if ([delegate isKindOfClass:[NSView class]]) {
			NSView *view = delegate;
			display = [view.window.screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue];
		}
	}
	if (!display) {
		display = CGMainDisplayID();
	}
	if (display == m->displayID) {
		return;
	}
	m->displayID = display;
	q1m_display_clock_stop();
	double refresh = q1m_display_refresh(display);
	pthread_mutex_lock(&m->onWayLock);
	m->refresh = refresh;
	m->asyncFastFlips = m->asyncSlowFlips = 0;
	m->asyncComposited = NO;
	pthread_cond_broadcast(&m->onWayCond);
	pthread_mutex_unlock(&m->onWayLock);
	q1m_display_clock_start(display);
}

static void q1m_set_present_idle(Q1MRuntime *m, BOOL idle)
{
	pthread_mutex_lock(&m->onWayLock);
	m->onWayIdle = idle;
	pthread_cond_broadcast(&m->onWayCond);
	pthread_mutex_unlock(&m->onWayLock);
}

static q1m_present_mode_t q1m_parse_present_mode(void)
{
	const char *value = getenv("Q1M_PRESENT");

	if (value && *value) {
		if (strcmp(value, "tear") == 0) {
			return Q1M_PRESENT_TEAR;
		}
		if (strcmp(value, "mailbox") == 0) {
			return Q1M_PRESENT_MAILBOX;
		}
		if (strcmp(value, "wait") == 0) {
			return Q1M_PRESENT_WAIT;
		}
		if (strcmp(value, "async") == 0) {
			return Q1M_PRESENT_ASYNC;
		}
	}
	return Q1M_PRESENT_ASYNC;
}

static double q1m_parse_fixed_lead(void)
{
	const char *value = getenv("Q1M_PRESENT_LEAD");
	double lead = value ? (atof(value) / 1000.0) : 0.0;

	if (lead < 0.0 || lead > 0.1) {
		lead = 0.0;
	}
	return lead;
}

static double q1m_present_lead(Q1MRuntime *m, double margin)
{
	if (m->fixedLead > 0.0) {
		return m->fixedLead;
	}
	return m->refresh + (margin > 0.0 ? margin : Q1M_MARGIN_START);
}

static void q1m_count_flip_locked(Q1MRuntime *m, char kind, double presented, double flipped,
                                  double target, uintptr_t drawableId, double returned)
{
	double vsync = 0.0, period = 0.0;
	double reported = CACurrentMediaTime();

	q1m_trace_line("F %c %.6f %.6f %.6f %.6f %lx %.6f\n",
		kind, presented, flipped, reported, target,
		(unsigned long)drawableId, returned);

	if (m->flipCount < Q1M_FLIP_SAMPLES) {
		m->flipDelay[m->flipCount] = (float)(flipped - presented);
		m->flipReport[m->flipCount] = (float)(reported - flipped);
		m->flipCount++;
	}
	if (q1m_display_vsync(&vsync, &period)) {
		double phase = fmod(flipped - vsync, period) / period;
		int bin;
		if (phase < 0.0) {
			phase += 1.0;
		}
		bin = (int)(phase * 10.0);
		if (bin < 0) {
			bin = 0;
		}
		else if (bin > 9) {
			bin = 9;
		}
		m->flipPhase[bin]++;
		m->phaseCos += cos(2.0 * M_PI * phase);
		m->phaseSin += sin(2.0 * M_PI * phase);
		m->phaseCount++;
	}
}

void q1m_present_record_gpu_time(Q1MRuntime *m, double gpuSec)
{
	if (!m || gpuSec <= 0.0) {
		return;
	}
	os_unfair_lock_lock(&m->statsLock);
	m->gpuSum += gpuSec;
	if (gpuSec > m->gpuWorst) {
		m->gpuWorst = gpuSec;
	}
	m->gpuCount++;
	if (m->gpuSampleCount < Q1M_FLIP_SAMPLES) {
		m->gpuSamples[m->gpuSampleCount++] = (float)(gpuSec * 1000.0);
	}
	os_unfair_lock_unlock(&m->statsLock);
}

void q1m_present_record_present_gpu_time(Q1MRuntime *m, double gpuSec)
{
	if (!m || gpuSec <= 0.0) {
		return;
	}
	os_unfair_lock_lock(&m->statsLock);
	m->presentGpuSum += gpuSec;
	if (gpuSec > m->presentGpuWorst) {
		m->presentGpuWorst = gpuSec;
	}
	m->presentGpuCount++;
	os_unfair_lock_unlock(&m->statsLock);
}

void q1m_present_record_submit_time(Q1MRuntime *m, double submitSec)
{
	if (!m || submitSec <= 0.0) {
		return;
	}
	os_unfair_lock_lock(&m->statsLock);
	m->submitSum += submitSec;
	m->submitCount++;
	if (m->submitSampleCount < Q1M_FLIP_SAMPLES) {
		m->submitSamples[m->submitSampleCount++] = (float)(submitSec * 1000.0);
	}
	os_unfair_lock_unlock(&m->statsLock);
}

void q1m_present_notify_offscreen_complete(Q1MRuntime *m, double swapped, uintptr_t texId)
{
	double now;

	if (!m) {
		return;
	}
	now = CACurrentMediaTime();
	if (now <= swapped) {
		now = swapped + 1e-6;
	}
	os_unfair_lock_lock(&m->statsLock);
	q1m_count_flip_locked(m, 't', swapped, now, 0.0, texId, 0.0);
	os_unfair_lock_unlock(&m->statsLock);
}

static int q1m_compare_floats(const void *a, const void *b)
{
	float x = *(const float *)a;
	float y = *(const float *)b;
	return (x < y) ? -1 : (x > y) ? 1 : 0;
}

void q1m_present_log_stats_if_due(Q1MRuntime *m, BOOL force)
{
	float delays[Q1M_FLIP_SAMPLES];
	float reports[Q1M_FLIP_SAMPLES];
	float gpuMs[Q1M_FLIP_SAMPLES];
	float frameMs[Q1M_FLIP_SAMPLES];
	float submitMs[Q1M_FLIP_SAMPLES];
	uint32_t phase[10];
	uint32_t n, phases, gpuCount, gpuN, presentGpuCount, frameN, submitN, submitCount;
	double phaseCos, phaseSin, gpuSum, gpuWorst, presentGpuSum, presentGpuWorst, submitSum;
	uint64_t shown, dropped, late, frames, winDraws, winInplace, winPost, winEncoders;
	double now, elapsed, fps, encPerFrame;
	uint64_t allocBytes;

	if (!m || m->statsInterval == 0) {
		return;
	}
	if (!force && m->statsFrames < m->statsInterval) {
		return;
	}
	if (force && m->statsFrames == 0) {
		return;
	}

	now = CACurrentMediaTime();
	frames = m->statsFrames;
	elapsed = now - m->statsWindowStart;
	fps = (elapsed > 1e-6) ? ((double)frames / elapsed) : 0.0;
	m->statsFrames = 0;
	m->statsWindowStart = now;
	winDraws = m->statsDraws;
	m->statsDraws = 0;
	winInplace = m->statsPresentInplace;
	m->statsPresentInplace = 0;
	winPost = m->statsPresentPost;
	m->statsPresentPost = 0;
	winEncoders = m->statsRenderEncoders;
	m->statsRenderEncoders = 0;
	encPerFrame = frames > 0 ? ((double)winEncoders / (double)frames) : 0.0;

	q1m_trace_flush();

	os_unfair_lock_lock(&m->statsLock);
	shown = m->shown;
	dropped = m->dropped;
	late = m->late;
	m->shown = m->dropped = m->late = 0;
	n = m->flipCount;
	if (n > 0) {
		memcpy(delays, m->flipDelay, n * sizeof(float));
		memcpy(reports, m->flipReport, n * sizeof(float));
	}
	gpuN = m->gpuSampleCount;
	if (gpuN > 0) {
		memcpy(gpuMs, m->gpuSamples, gpuN * sizeof(float));
	}
	frameN = m->frameSampleCount;
	if (frameN > 0) {
		memcpy(frameMs, m->frameSamples, frameN * sizeof(float));
	}
	submitN = m->submitSampleCount;
	if (submitN > 0) {
		memcpy(submitMs, m->submitSamples, submitN * sizeof(float));
	}
	memcpy(phase, m->flipPhase, sizeof(phase));
	phaseCos = m->phaseCos;
	phaseSin = m->phaseSin;
	phases = m->phaseCount;
	gpuSum = m->gpuSum;
	gpuWorst = m->gpuWorst;
	gpuCount = m->gpuCount;
	presentGpuSum = m->presentGpuSum;
	presentGpuWorst = m->presentGpuWorst;
	presentGpuCount = m->presentGpuCount;
	submitSum = m->submitSum;
	submitCount = m->submitCount;
	m->gpuSum = m->gpuWorst = 0.0;
	m->gpuCount = 0;
	m->gpuSampleCount = 0;
	m->presentGpuSum = m->presentGpuWorst = 0.0;
	m->presentGpuCount = 0;
	m->frameSampleCount = 0;
	m->submitSum = 0.0;
	m->submitCount = 0;
	m->submitSampleCount = 0;
	m->flipCount = 0;
	m->phaseCount = 0;
	m->phaseCos = m->phaseSin = 0.0;
	memset(m->flipPhase, 0, sizeof(m->flipPhase));
	os_unfair_lock_unlock(&m->statsLock);

	allocBytes = m->device ? (uint64_t)m->device.currentAllocatedSize : 0;

	double gpuAvgMs = gpuCount ? (gpuSum / (double)gpuCount * 1000.0) : 0.0;
	double gpuWorstMs = gpuWorst * 1000.0;
	double presentGpuAvgMs = presentGpuCount ? (presentGpuSum / (double)presentGpuCount * 1000.0) : 0.0;
	double presentGpuWorstMs = presentGpuWorst * 1000.0;
	double gpuP99Ms = 0.0;
	if (gpuN > 0) {
		qsort(gpuMs, gpuN, sizeof(float), q1m_compare_floats);
		gpuP99Ms = (double)gpuMs[(uint32_t)((double)(gpuN - 1) * 0.99)];
	}
	double frameP50Ms = 0.0, frameP99Ms = 0.0;
	if (frameN > 0) {
		qsort(frameMs, frameN, sizeof(float), q1m_compare_floats);
		frameP50Ms = (double)frameMs[frameN / 2];
		frameP99Ms = (double)frameMs[(uint32_t)((double)(frameN - 1) * 0.99)];
	}
	double submitAvgMs = submitCount ? (submitSum / (double)submitCount * 1000.0) : 0.0;
	double submitP99Ms = 0.0;
	if (submitN > 0) {
		qsort(submitMs, submitN, sizeof(float), q1m_compare_floats);
		submitP99Ms = (double)submitMs[(uint32_t)((double)(submitN - 1) * 0.99)];
	}
	double p50Ms = 0.0, p99Ms = 0.0;
	if (n > 0) {
		qsort(delays, n, sizeof(float), q1m_compare_floats);
		qsort(reports, n, sizeof(float), q1m_compare_floats);
		p50Ms = (double)delays[n / 2] * 1000.0;
		p99Ms = (double)delays[(uint32_t)((double)(n - 1) * 0.99)] * 1000.0;
	}

	double vsync = 0.0, period = 0.0;
	double meanMs = 0.0, togetherPct = 0.0;
	q1m_display_vsync(&vsync, &period);
	if (phases > 0) {
		double mean = atan2(phaseSin, phaseCos) / (2.0 * M_PI);
		if (mean < -0.25) {
			mean += 1.0;
		}
		meanMs = mean * period * 1000.0;
		togetherPct = sqrt(phaseCos * phaseCos + phaseSin * phaseSin) / (double)phases * 100.0;
	}

	fprintf(stderr,
		"q1mtl: stats frames=%llu fps=%.1f gpu_avg=%.2fms gpu_p99=%.2fms gpu_worst=%.2fms "
		"flip_p50=%.2fms flip_p99=%.2fms shown=%llu dropped=%llu late=%llu "
		"phase=%.2fms/%.0f%% [%u %u %u %u %u %u %u %u %u %u] alloc=%.2fMB (%llu) "
		"draws=%llu frame_p50=%.2fms frame_p99=%.2fms submit_avg=%.2fms submit_p99=%.2fms "
		"present_gpu_avg=%.2fms present_gpu_worst=%.2fms "
		"present_inplace=%llu present_post=%llu enc_per_frame=%.2f\n",
		(unsigned long long)frames, fps, gpuAvgMs, gpuP99Ms, gpuWorstMs,
		p50Ms, p99Ms,
		(unsigned long long)shown, (unsigned long long)dropped, (unsigned long long)late,
		meanMs, togetherPct,
		phase[0], phase[1], phase[2], phase[3], phase[4],
		phase[5], phase[6], phase[7], phase[8], phase[9],
		(double)allocBytes / (1024.0 * 1024.0),
		(unsigned long long)allocBytes,
		(unsigned long long)winDraws,
		frameP50Ms, frameP99Ms, submitAvgMs, submitP99Ms,
		presentGpuAvgMs, presentGpuWorstMs,
		(unsigned long long)winInplace,
		(unsigned long long)winPost,
		encPerFrame);
	fflush(stderr);
}

static void *q1m_async_presenter_main(void *arg)
{
	Q1MRuntime *m = (__bridge Q1MRuntime *)arg;
	uint64_t shownSeq = 0;

	atomic_fetch_add(&g_q1m_active_presenter_threads, 1);
	pthread_setname_np("q1m present");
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
			while (!m->asyncStop && (m->asyncIdle || m->asyncSeq == shownSeq)) {
				pthread_cond_wait(&m->asyncCond, &m->asyncLock);
			}
			stop = m->asyncStop;
			m->asyncBusy = !stop;
			pthread_mutex_unlock(&m->asyncLock);
			if (stop) {
				break;
			}

			if (m->oneOnItsWay) {
				const struct timespec timeout = { 0, 100000000 };
				pthread_mutex_lock(&m->onWayLock);
				while (!m->onWayIdle && m->asyncComposited && m->asyncOnWay > 0) {
					if (pthread_cond_timedwait_relative_np(&m->onWayCond, &m->onWayLock, &timeout)) {
						break;
					}
				}
				stop = m->onWayIdle;
				pthread_mutex_unlock(&m->onWayLock);
				if (stop) {
					continue;
				}
			}

			asked = CACurrentMediaTime();
			drawable = m->layer ? [m->layer nextDrawable] : nil;
			q1m_trace_line("N %.6f %.3f\n", asked, (CACurrentMediaTime() - asked) * 1000.0);
			if (!drawable) {
				continue;
			}

			pthread_mutex_lock(&m->asyncLock);
			while (!m->asyncStop && !m->asyncIdle && m->asyncPartial) {
				pthread_cond_wait(&m->asyncCond, &m->asyncLock);
			}
			source = m->asyncPresentTex;
			seq = m->asyncSeq;
			swapped = m->asyncSwapTime;

			if (m->asyncStop || m->asyncIdle || seq == shownSeq || !source ||
			    drawable.texture.width != source.width ||
			    drawable.texture.height != source.height ||
			    !(cb = [m->presentQueue commandBuffer])) {
				if (!m->asyncStop && !m->asyncIdle && seq != shownSeq) {
					shownSeq = seq;
				}
				pthread_mutex_unlock(&m->asyncLock);
				continue;
			}

			cb.label = @"q1m.present.async";
			if (m->renderReady) {
				[cb encodeWaitForEvent:m->renderReady value:m->asyncReady];
			}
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
			__weak Q1MRuntime *weakM = m;
			[cb addCompletedHandler:^(id<MTLCommandBuffer> completed) {
				Q1MRuntime *live = weakM;
				double gpu = completed.GPUEndTime - completed.GPUStartTime;
				if (live && gpu > 0.0) {
					q1m_present_record_present_gpu_time(live, gpu);
				}
			}];
			[drawable addPresentedHandler:^(id<MTLDrawable> flipped) {
				Q1MRuntime *live = weakM;
				if (!live) {
					return;
				}
				double vsync, period;
				BOOL clocked = q1m_display_vsync(&vsync, &period);
				double when = flipped.presentedTime;
				pthread_mutex_lock(&live->onWayLock);
				if (!clocked || period < 1.0 / 500 || period > 1.0 / 24) {
					period = live->refresh;
				}
				live->asyncOnWay--;
				BOOL previous = live->asyncComposited;
				if (when > 0.0) {
					double took = when - swapped;
					if (took > period * 2.2) {
						live->asyncFastFlips = 0;
						if (++live->asyncSlowFlips >= 3) {
							live->asyncComposited = YES;
						}
					}
					else if (took < period * 1.4) {
						live->asyncSlowFlips = 0;
						if (++live->asyncFastFlips >= 12) {
							live->asyncComposited = NO;
						}
					}
				}
				BOOL composited = live->asyncComposited;
				pthread_cond_broadcast(&live->onWayCond);
				pthread_mutex_unlock(&live->onWayLock);
				if (when > 0.0) {
					os_unfair_lock_lock(&live->statsLock);
					live->lastVblank = when;
					q1m_count_flip_locked(live, 't', swapped, when, 0.0, texId, 0.0);
					os_unfair_lock_unlock(&live->statsLock);
				}
				if (previous != composited) {
					q1m_trace_line("C %d %.6f\n", composited, when);
				}
			}];

			pthread_mutex_lock(&m->onWayLock);
			m->asyncOnWay++;
			pthread_mutex_unlock(&m->onWayLock);

			if (m->renderReady) {
				m->slotBlit[m->asyncSlot] = cb;
			}
			m->lastPresentCB = cb;
			[cb presentDrawable:drawable];
			[cb commit];
			pthread_mutex_unlock(&m->asyncLock);

			os_unfair_lock_lock(&m->statsLock);
			m->shown++;
			if (seq > shownSeq + 1) {
				m->dropped += (seq - shownSeq - 1);
			}
			os_unfair_lock_unlock(&m->statsLock);
			shownSeq = seq;
		}
	}

	atomic_fetch_sub(&g_q1m_active_presenter_threads, 1);
	return NULL;
}

void q1m_present_async_pause(Q1MRuntime *m)
{
	if (!m) {
		return;
	}
	pthread_mutex_lock(&m->asyncLock);
	if (m->asyncStarted && !m->asyncIdle) {
		m->asyncIdle = YES;
		q1m_set_present_idle(m, YES);
		pthread_cond_broadcast(&m->asyncCond);
		while (m->asyncBusy) {
			pthread_cond_wait(&m->asyncCond, &m->asyncLock);
		}
	}
	pthread_mutex_unlock(&m->asyncLock);
}

static bool q1m_frame_is_shown(Q1MRuntime *m, int interval, double now)
{
	q1m_present_mode_t mode = m->presentMode;
	int inFlight;
	double lastVblank, margin, lead, next;

	if (interval > 0 || mode == Q1M_PRESENT_WAIT) {
		return true;
	}

	os_unfair_lock_lock(&m->statsLock);
	inFlight = m->inFlight;
	lastVblank = m->lastVblank;
	margin = m->margin;
	os_unfair_lock_unlock(&m->statsLock);

	if (inFlight >= (mode == Q1M_PRESENT_TEAR ? 3 : 2)) {
		if (now - m->lastPresent < m->refresh * 2.0) {
			return false;
		}
		os_unfair_lock_lock(&m->statsLock);
		m->inFlight = 0;
		os_unfair_lock_unlock(&m->statsLock);
	}
	if (mode == Q1M_PRESENT_TEAR) {
		return true;
	}

	lead = q1m_present_lead(m, margin);
	if (lastVblank <= 0.0 || now - lastVblank > 1.0) {
		return (now - m->lastPresent) >= (m->refresh * 0.95);
	}

	next = lastVblank + ceil((now + lead - lastVblank) / m->refresh) * m->refresh;
	if (next - m->targetVblank < m->refresh * 0.5) {
		return false;
	}
	if (m->frameTime > 0.0 && now + m->frameTime <= next - lead) {
		return false;
	}
	m->targetVblank = next;
	return true;
}

static void q1m_present_direct(Q1MRuntime *m, uint32_t slot, int interval, double now)
{
	double lastVblank;
	os_unfair_lock_lock(&m->statsLock);
	lastVblank = m->lastVblank;
	os_unfair_lock_unlock(&m->statsLock);

	bool sync = (interval > 0 || m->presentMode == Q1M_PRESENT_MAILBOX);
	bool aimed = (interval == 0 && m->presentMode == Q1M_PRESENT_MAILBOX &&
	              lastVblank > 0.0 && m->fixedLead <= 0.0);
	double target = m->targetVblank;
	double refresh = m->refresh;
	double asked;
	id<CAMetalDrawable> drawable;
	id<MTLCommandBuffer> cb;
	id<MTLBlitCommandEncoder> blit;
	id<MTLTexture> source = (slot < Q1M_FRAME_SLOTS) ? m->slotPresentTex[slot] : nil;
	uintptr_t texId;

	if (!m->layer || !source) {
		return;
	}

	if (m->displaySync != (int)sync) {
		m->layer.displaySyncEnabled = sync ? YES : NO;
		m->displaySync = (int)sync;
	}

	asked = CACurrentMediaTime();
	drawable = [m->layer nextDrawable];
	q1m_trace_line("W %.6f %.3f\n", now, (CACurrentMediaTime() - asked) * 1000.0);
	if (!drawable) {
		return;
	}
	if (drawable.texture.width != source.width || drawable.texture.height != source.height) {
		return;
	}

	cb = [m->queue commandBuffer];
	if (!cb) {
		return;
	}
	cb.label = @"q1m.present.sync";

	blit = [cb blitCommandEncoder];
	if (!blit) {
		return;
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

	os_unfair_lock_lock(&m->statsLock);
	m->inFlight++;
	os_unfair_lock_unlock(&m->statsLock);

	texId = (uintptr_t)(__bridge void *)drawable.texture;
	__weak Q1MRuntime *weakM = m;
	[cb addCompletedHandler:^(id<MTLCommandBuffer> completed) {
		Q1MRuntime *live = weakM;
		double gpu = completed.GPUEndTime - completed.GPUStartTime;
		if (live && gpu > 0.0) {
			q1m_present_record_present_gpu_time(live, gpu);
		}
	}];
	[drawable addPresentedHandler:^(id<MTLDrawable> flipped) {
		Q1MRuntime *live = weakM;
		if (!live) {
			return;
		}
		os_unfair_lock_lock(&live->statsLock);
		if (live->inFlight > 0) {
			live->inFlight--;
		}
		if (flipped.presentedTime > 0.0) {
			live->lastVblank = flipped.presentedTime;
			q1m_count_flip_locked(live, sync ? 's' : 't', now, flipped.presentedTime, 0.0, texId, 0.0);
			if (aimed) {
				double margin = live->margin > 0.0 ? live->margin : Q1M_MARGIN_START;
				if (flipped.presentedTime - target > refresh * 0.5) {
					live->late++;
					margin += 0.0005;
				}
				else {
					margin -= 0.00001;
				}
				live->margin = margin < Q1M_MARGIN_MIN ? Q1M_MARGIN_MIN
				             : margin > Q1M_MARGIN_MAX ? Q1M_MARGIN_MAX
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
}

static int q1m_effective_swap_interval(Q1MRuntime *m)
{
	int interval = r_swapInterval.integer;

	if (interval == 0 && m && m->swapInterval > 0) {
		interval = m->swapInterval;
	}
	if (vid_vsync_lag_fix.integer > 0 && interval != 0) {
		return 1;
	}
	return interval > 0 ? 1 : 0;
}

void q1m_present_set_swap_interval(Q1MRuntime *m, int interval)
{
	if (!m) {
		return;
	}
	m->swapInterval = interval;
	if (!m->offscreen && m->layer) {
		int eff = q1m_effective_swap_interval(m);
		if (eff > 0 || m->presentMode == Q1M_PRESENT_WAIT || m->presentMode == Q1M_PRESENT_MAILBOX) {
			bool sync = (eff > 0 || m->presentMode == Q1M_PRESENT_MAILBOX);
			q1m_present_async_pause(m);
			if (m->displaySync != (int)sync) {
				m->layer.displaySyncEnabled = sync ? YES : NO;
				m->displaySync = (int)sync;
			}
		}
	}
}

void q1m_present_init(Q1MRuntime *m)
{
	const char *oneEnv = getenv("Q1M_ONE_ON_ITS_WAY");
	const char *statsEnv = getenv("Q1M_STATS");

	m->presentMode = q1m_parse_present_mode();
	m->fixedLead = q1m_parse_fixed_lead();
	m->oneOnItsWay = (oneEnv && *oneEnv) ? (oneEnv[0] != '0') : YES;
	m->refresh = 1.0 / 60.0;
	m->statsInterval = (statsEnv && *statsEnv && atoi(statsEnv) > 0) ? (uint64_t)atoi(statsEnv) : 0;
	m->statsFrames = 0;
	m->statsDraws = 0;
	m->statsWindowStart = CACurrentMediaTime();
	m->swapInterval = r_swapInterval.integer;
	q1m_trace_enable();

	if (!m->offscreen && m->layer) {
		m->latencyActivity = [[NSProcessInfo processInfo]
			beginActivityWithOptions:NSActivityUserInitiatedAllowingIdleSystemSleep | NSActivityLatencyCritical
			reason:@"Quake frame pacing"];
		q1m_sync_display(m, m->statsWindowStart);
		if (m->presentMode == Q1M_PRESENT_ASYNC) {
			m->presentQueue = [m->device newCommandQueue];
			m->renderReady = m->presentQueue ? [m->device newEvent] : nil;
			if (!m->renderReady) {
				m->presentQueue = m->queue;
			}
		}
	}
}

void q1m_present_shutdown(Q1MRuntime *m)
{
	if (!m) {
		return;
	}

	pthread_mutex_lock(&m->asyncLock);
	BOOL started = m->asyncStarted;
	pthread_t tid = m->asyncThread;
	m->asyncStop = YES;
	q1m_set_present_idle(m, YES);
	m->asyncIdle = YES;
	pthread_cond_broadcast(&m->asyncCond);
	pthread_mutex_unlock(&m->asyncLock);

	if (started) {
		pthread_join(tid, NULL);
		pthread_mutex_lock(&m->asyncLock);
		m->asyncStarted = NO;
		pthread_mutex_unlock(&m->asyncLock);
	}

	q1m_display_clock_stop();
	if (m->latencyActivity) {
		[[NSProcessInfo processInfo] endActivity:m->latencyActivity];
		m->latencyActivity = nil;
	}
}

void q1m_present_frame(Q1MRuntime *m)
{
	if (!m) {
		return;
	}

	@autoreleasepool {
		double now = CACurrentMediaTime();
		int interval = q1m_effective_swap_interval(m);
		uint32_t slot = m->lastSubmittedSlot;
		double swapTime = ((m->offscreen || !m->layer) && m->slotSubmitTime[slot] > 0.0)
			? m->slotSubmitTime[slot]
			: now;

		q1m_trace_line("S %.6f %d %d\n", swapTime, interval, (int)m->presentMode);

		if (m->lastSwap > 0.0) {
			double dt = now - m->lastSwap;
			if (dt > 0.0 && dt < 0.1) {
				m->frameTime = (m->frameTime > 0.0) ? (m->frameTime * 0.9 + dt * 0.1) : dt;
			}
			if (dt > 0.0 && dt < 1.0) {
				os_unfair_lock_lock(&m->statsLock);
				if (m->frameSampleCount < Q1M_FLIP_SAMPLES) {
					m->frameSamples[m->frameSampleCount++] = (float)(dt * 1000.0);
				}
				os_unfair_lock_unlock(&m->statsLock);
			}
		}
		m->lastSwap = now;

		if (!m->offscreen && m->layer) {
			q1m_sync_display(m, now);
			BOOL useAsync = (interval == 0 && m->presentMode == Q1M_PRESENT_ASYNC) ? YES : NO;

			if (useAsync) {
				BOOL asyncOk = YES;
				if (m->displaySync != 0) {
					m->layer.displaySyncEnabled = NO;
					m->displaySync = 0;
				}
				pthread_mutex_lock(&m->asyncLock);
				m->asyncPresentTex = (slot < Q1M_FRAME_SLOTS) ? m->slotPresentTex[slot] : nil;
				m->asyncSlot = slot;
				m->asyncReady = m->framesRendered;
				if (m->asyncIdle) {
					q1m_set_present_idle(m, NO);
				}
				m->asyncSwapTime = now;
				m->asyncSeq++;
				m->asyncIdle = NO;
				if (!m->asyncStarted) {
					if (pthread_create(&m->asyncThread, NULL, q1m_async_presenter_main, (__bridge void *)m) == 0) {
						m->asyncStarted = YES;
					}
					else {
						fprintf(stderr, "q1mtl: failed to spawn async presenter thread; falling back to tear mode\n");
						m->presentMode = Q1M_PRESENT_TEAR;
						m->asyncIdle = YES;
						asyncOk = NO;
					}
				}
				if (asyncOk) {
					pthread_cond_broadcast(&m->asyncCond);
				}
				pthread_mutex_unlock(&m->asyncLock);

				if (!asyncOk) {
					useAsync = NO;
				}
			}
			if (!useAsync) {
				q1m_present_async_pause(m);
				if (q1m_frame_is_shown(m, interval, now)) {
					q1m_present_direct(m, slot, interval, now);
					os_unfair_lock_lock(&m->statsLock);
					m->shown++;
					os_unfair_lock_unlock(&m->statsLock);
				}
				else {
					os_unfair_lock_lock(&m->statsLock);
					m->dropped++;
					os_unfair_lock_unlock(&m->statsLock);
				}
			}
		}
		else {
			os_unfair_lock_lock(&m->statsLock);
			m->shown++;
			os_unfair_lock_unlock(&m->statsLock);
		}

		m->statsFrames++;
		q1m_present_log_stats_if_due(m, NO);
	}
}
