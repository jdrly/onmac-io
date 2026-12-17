// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ql-on-mac / q4-metal contributors

#ifdef OPENQ4_RENDERER_MTL_MODULE

#import <CoreVideo/CVBase.h>
#import <CoreVideo/CVReturn.h>
#include "q4m_metal.h"

extern "C" {
typedef struct __CVDisplayLink *CVDisplayLinkRef;
typedef CVReturn ( *CVDisplayLinkOutputCallback )(
	CVDisplayLinkRef displayLink,
	const CVTimeStamp *inNow,
	const CVTimeStamp *inOutputTime,
	CVOptionFlags flagsIn,
	CVOptionFlags *flagsOut,
	void *displayLinkContext );
CVReturn CVDisplayLinkCreateWithCGDisplay( CGDirectDisplayID displayID, CVDisplayLinkRef *displayLinkOut );
CVReturn CVDisplayLinkSetOutputCallback( CVDisplayLinkRef displayLink, CVDisplayLinkOutputCallback callback, void *userInfo );
CVReturn CVDisplayLinkStart( CVDisplayLinkRef displayLink );
CVReturn CVDisplayLinkStop( CVDisplayLinkRef displayLink );
void CVDisplayLinkRelease( CVDisplayLinkRef displayLink );
double CVDisplayLinkGetActualOutputVideoRefreshPeriod( CVDisplayLinkRef displayLink );
}

#define Q4M_MARGIN_START 0.002
#define Q4M_MARGIN_MIN   0.0005
#define Q4M_MARGIN_MAX   0.008

@protocol Q4MLayerViewProxy <NSObject>
@optional
- (id)window;
- (id)screen;
- (NSDictionary *)deviceDescription;
@end

static atomic_int g_q4m_active_presenter_threads = 0;

int q4m_present_active_thread_count( void ) {
	return atomic_load( &g_q4m_active_presenter_threads );
}

static FILE          *s_trace_file = NULL;
static int            s_trace_opened = 0;
static int            s_trace_ever_opened = 0;
static os_unfair_lock s_trace_lock = OS_UNFAIR_LOCK_INIT;

void q4m_trace_line( const char *format, ... ) {
	va_list args;

	os_unfair_lock_lock( &s_trace_lock );
	if ( !s_trace_opened ) {
		const char *path = getenv( "Q4M_FLIP_TRACE" );
		s_trace_opened = 1;
		if ( path && *path ) {
			const char *mode = s_trace_ever_opened ? "a" : "w";
			s_trace_file = fopen( path, mode );
			if ( s_trace_file ) {
				s_trace_ever_opened = 1;
				setvbuf( s_trace_file, NULL, _IOFBF, 1 << 20 );
			}
		}
	}
	if ( s_trace_file ) {
		va_start( args, format );
		vfprintf( s_trace_file, format, args );
		va_end( args );
	}
	os_unfair_lock_unlock( &s_trace_lock );
}

void q4m_trace_flush( void ) {
	os_unfair_lock_lock( &s_trace_lock );
	if ( s_trace_file ) {
		fflush( s_trace_file );
	}
	os_unfair_lock_unlock( &s_trace_lock );
}

void q4m_trace_close( void ) {
	os_unfair_lock_lock( &s_trace_lock );
	if ( s_trace_file ) {
		fflush( s_trace_file );
		fclose( s_trace_file );
		s_trace_file = NULL;
	}
	s_trace_opened = 0;
	os_unfair_lock_unlock( &s_trace_lock );
}

static struct {
	os_unfair_lock lock;
	double         vsync;
	double         period;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
	CVDisplayLinkRef link;
#pragma clang diagnostic pop
} s_display_clock = { OS_UNFAIR_LOCK_INIT, 0.0, 0.0, NULL };

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
static CVReturn q4m_display_link_fired( CVDisplayLinkRef link, const CVTimeStamp *now,
                                        const CVTimeStamp *output, CVOptionFlags flagsIn,
                                        CVOptionFlags *flagsOut, void *context ) {
	static mach_timebase_info_data_t timebase;
	(void)flagsIn;
	(void)flagsOut;
	(void)context;

	if ( !timebase.denom ) {
		mach_timebase_info( &timebase );
	}
	const double period = CVDisplayLinkGetActualOutputVideoRefreshPeriod( link );
	const double nowSec = (double)now->hostTime * (double)timebase.numer / (double)timebase.denom * 1e-9;
	const double outSec = (double)output->hostTime * (double)timebase.numer / (double)timebase.denom * 1e-9;

	q4m_trace_line( "L %.6f %.6f %.6f\n", nowSec, outSec, period );

	os_unfair_lock_lock( &s_display_clock.lock );
	s_display_clock.vsync = outSec;
	if ( period > 0.001 && period < 0.1 ) {
		s_display_clock.period = period;
	}
	os_unfair_lock_unlock( &s_display_clock.lock );
	return kCVReturnSuccess;
}

static CGDirectDisplayID q4m_layer_display_id( CAMetalLayer *layer ) {
	CALayer *cur = layer;

	for ( int depth = 0; cur && depth < 4; depth++ ) {
		id delegate = cur.delegate;
		if ( delegate && [delegate respondsToSelector:@selector(window)] ) {
			id win = [(id<Q4MLayerViewProxy>)delegate window];
			if ( win && [win respondsToSelector:@selector(screen)] ) {
				id screen = [(id<Q4MLayerViewProxy>)win screen];
				if ( screen && [screen respondsToSelector:@selector(deviceDescription)] ) {
					NSDictionary *desc = [(id<Q4MLayerViewProxy>)screen deviceDescription];
					if ( [desc isKindOfClass:[NSDictionary class]] ) {
						id num = [desc objectForKey:@"NSScreenNumber"];
						if ( [num isKindOfClass:[NSNumber class]] ) {
							const CGDirectDisplayID did = (CGDirectDisplayID)[(NSNumber *)num unsignedIntValue];
							if ( did != kCGNullDirectDisplay ) {
								return did;
							}
						}
					}
				}
			}
			break;
		}
		cur = cur.superlayer;
	}
	return CGMainDisplayID();
}

static void q4m_display_clock_start( CGDirectDisplayID did ) {
	CVDisplayLinkRef link = NULL;
	const CGDirectDisplayID target = ( did != kCGNullDirectDisplay ) ? did : CGMainDisplayID();

	os_unfair_lock_lock( &s_display_clock.lock );
	if ( s_display_clock.link ) {
		os_unfair_lock_unlock( &s_display_clock.lock );
		return;
	}
	os_unfair_lock_unlock( &s_display_clock.lock );

	if ( CVDisplayLinkCreateWithCGDisplay( target, &link ) != kCVReturnSuccess ) {
		link = NULL;
	}
	if ( !link && target != CGMainDisplayID() ) {
		if ( CVDisplayLinkCreateWithCGDisplay( CGMainDisplayID(), &link ) != kCVReturnSuccess ) {
			link = NULL;
		}
	}
	if ( !link ) {
		return;
	}
	if ( CVDisplayLinkSetOutputCallback( link, q4m_display_link_fired, NULL ) != kCVReturnSuccess ||
	     CVDisplayLinkStart( link ) != kCVReturnSuccess ) {
		CVDisplayLinkRelease( link );
		return;
	}

	os_unfair_lock_lock( &s_display_clock.lock );
	s_display_clock.link = link;
	os_unfair_lock_unlock( &s_display_clock.lock );
}

static void q4m_display_clock_stop( void ) {
	CVDisplayLinkRef link = NULL;

	os_unfair_lock_lock( &s_display_clock.lock );
	link = s_display_clock.link;
	s_display_clock.link = NULL;
	s_display_clock.vsync = 0.0;
	s_display_clock.period = 0.0;
	os_unfair_lock_unlock( &s_display_clock.lock );

	if ( link ) {
		CVDisplayLinkStop( link );
		CVDisplayLinkRelease( link );
	}
}
#pragma clang diagnostic pop

static bool q4m_display_vsync( double *vsync, double *period ) {
	os_unfair_lock_lock( &s_display_clock.lock );
	*vsync = s_display_clock.vsync;
	*period = s_display_clock.period;
	os_unfair_lock_unlock( &s_display_clock.lock );
	return *vsync > 0.0 && *period > 0.0;
}

static double q4m_clamp_refresh_period( double period ) {
	if ( period < ( 1.0 / 500.0 ) ) {
		return 1.0 / 500.0;
	}
	if ( period > ( 1.0 / 24.0 ) ) {
		return 1.0 / 24.0;
	}
	return period;
}

static double q4m_display_refresh( CGDirectDisplayID did ) {
	const CGDirectDisplayID target = ( did != kCGNullDirectDisplay ) ? did : CGMainDisplayID();
	CGDisplayModeRef mode = CGDisplayCopyDisplayMode( target );
	double rate = mode ? CGDisplayModeGetRefreshRate( mode ) : 0.0;
	if ( mode ) {
		CGDisplayModeRelease( mode );
	}
	if ( ( rate < 24.0 || rate > 500.0 ) && target != CGMainDisplayID() ) {
		mode = CGDisplayCopyDisplayMode( CGMainDisplayID() );
		rate = mode ? CGDisplayModeGetRefreshRate( mode ) : 0.0;
		if ( mode ) {
			CGDisplayModeRelease( mode );
		}
	}
	return ( rate >= 24.0 && rate <= 500.0 ) ? ( 1.0 / rate ) : ( 1.0 / 60.0 );
}

static double q4m_effective_refresh_period( Q4MRuntime *m ) {
	double vsync = 0.0;
	double period = 0.0;

	if ( q4m_display_vsync( &vsync, &period ) && period > 0.0 ) {
		return q4m_clamp_refresh_period( period );
	}
	os_unfair_lock_lock( &m->statsLock );
	period = m->refresh;
	os_unfair_lock_unlock( &m->statsLock );
	if ( period <= 0.0 ) {
		period = 1.0 / 60.0;
	}
	return q4m_clamp_refresh_period( period );
}

void q4m_present_sync_display( Q4MRuntime *m ) {
	if ( !m || m->offscreen || !m->layer ) {
		return;
	}
	const CGDirectDisplayID did = q4m_layer_display_id( m->layer );
	if ( did == m->displayID ) {
		return;
	}
	const double refresh = q4m_display_refresh( did );
	m->displayID = did;
	os_unfair_lock_lock( &m->statsLock );
	m->refresh = refresh;
	os_unfair_lock_unlock( &m->statsLock );

	pthread_mutex_lock( &m->onWayLock );
	m->asyncSlowFlips = 0;
	m->asyncFastFlips = 0;
	m->asyncComposited = NO;
	pthread_cond_broadcast( &m->onWayCond );
	pthread_mutex_unlock( &m->onWayLock );

	const char *traceEnv = getenv( "Q4M_FLIP_TRACE" );
	if ( traceEnv && *traceEnv ) {
		q4m_display_clock_stop();
		q4m_display_clock_start( did );
	}
}

static q4m_present_mode_t q4m_parse_present_mode( void ) {
	const char *value = getenv( "Q4M_PRESENT" );
	if ( value && *value ) {
		if ( strcmp( value, "tear" ) == 0 ) {
			return Q4M_PRESENT_TEAR;
		}
		if ( strcmp( value, "mailbox" ) == 0 ) {
			return Q4M_PRESENT_MAILBOX;
		}
		if ( strcmp( value, "wait" ) == 0 ) {
			return Q4M_PRESENT_WAIT;
		}
		if ( strcmp( value, "async" ) == 0 ) {
			return Q4M_PRESENT_ASYNC;
		}
	}
	return Q4M_PRESENT_ASYNC;
}

static double q4m_present_lead( Q4MRuntime *m, double margin ) {
	return m->refresh + ( margin > 0.0 ? margin : Q4M_MARGIN_START );
}

static const bool s_profile = getenv( "Q4M_PROFILE" ) != nullptr;

static void q4m_count_flip_locked( Q4MRuntime *m, char kind, double presented, double flipped,
                                   double target, uintptr_t drawableId, double returned, int frame ) {
	const double reported = CACurrentMediaTime();

	q4m_trace_line( s_profile ? "F %c %.6f %.6f %.6f %.6f %lx %.6f %d\n" : "F %c %.6f %.6f %.6f %.6f %lx %.6f\n",
		kind, presented, flipped, reported, target,
		(unsigned long)drawableId, returned, frame );

	if ( m->flipCount < Q4M_FLIP_SAMPLES ) {
		m->flipDelay[ m->flipCount ] = (float)( flipped - presented );
		m->flipCount++;
	}
}

bool Q4M_Backend_PollTiming( q4m_gpu_sample_t *sample ) {
	Q4MRuntime *m = g_q4m;
	if ( !m || !m->queue ) {
		return false;
	}
	if ( sample ) {
		os_unfair_lock_lock( &m->statsLock );
		*sample = m->completedTiming;
		m->completedTiming.microseconds = 0;
		os_unfair_lock_unlock( &m->statsLock );
	}
	return true;
}

bool Q4M_Backend_TestTiming( void ) {
	Q4MRuntime *m = g_q4m;
	if ( !m || !m->queue ) {
		return false;
	}
	@autoreleasepool {
		id<MTLCommandBuffer> cb = [m->queue commandBuffer];
		id<MTLBuffer> buf = [m->device newBufferWithLength:4096 options:MTLResourceStorageModePrivate];
		if ( !cb || !buf ) return false;
		id<MTLBlitCommandEncoder> blit = [cb blitCommandEncoder];
		[blit fillBuffer:buf range:NSMakeRange( 0, buf.length ) value:0];
		[blit endEncoding];
		[cb commit];
		[cb waitUntilCompleted];
		return cb.status == MTLCommandBufferStatusCompleted && cb.GPUEndTime > cb.GPUStartTime;
	}
}

void q4m_present_record_gpu_time( Q4MRuntime *m, double gpuSec, int frame, unsigned int generation ) {
	if ( !m || gpuSec <= 0.0 ) {
		return;
	}
	os_unfair_lock_lock( &m->statsLock );
	if ( frame != -1 ) {
		m->completedTiming = { frame, generation, (uint64_t)( gpuSec * 1e6 + 0.5 ) };
	}
	m->gpuSum += gpuSec;
	if ( gpuSec > m->gpuWorst ) {
		m->gpuWorst = gpuSec;
	}
	m->gpuCount++;
	if ( m->gpuSampleCount < Q4M_FLIP_SAMPLES ) {
		m->gpuSamples[ m->gpuSampleCount++ ] = (float)( gpuSec * 1000.0 );
	}
	os_unfair_lock_unlock( &m->statsLock );
}

void q4m_present_notify_offscreen_complete( Q4MRuntime *m, double swapped, uintptr_t texId, int frame ) {
	if ( !m ) {
		return;
	}
	double now = CACurrentMediaTime();
	if ( now <= swapped ) {
		now = swapped + 1e-6;
	}
	os_unfair_lock_lock( &m->statsLock );
	q4m_count_flip_locked( m, 't', swapped, now, 0.0, texId, 0.0, frame );
	os_unfair_lock_unlock( &m->statsLock );
}

static int q4m_compare_floats( const void *a, const void *b ) {
	const float x = *(const float *)a;
	const float y = *(const float *)b;
	return ( x < y ) ? -1 : ( x > y ) ? 1 : 0;
}

void q4m_present_log_stats_if_due( Q4MRuntime *m, BOOL force ) {
	float delays[ Q4M_FLIP_SAMPLES ];
	float gpuMs[ Q4M_FLIP_SAMPLES ];

	if ( !m || m->statsInterval == 0 ) {
		return;
	}
	if ( !force && m->statsFrames < m->statsInterval ) {
		return;
	}
	if ( force && m->statsFrames == 0 ) {
		return;
	}

	const double now = CACurrentMediaTime();
	const uint64_t frames = m->statsFrames;
	const double elapsed = now - m->statsWindowStart;
	const double fps = ( elapsed > 1e-6 ) ? ( (double)frames / elapsed ) : 0.0;
	const uint64_t winDraws = m->statsDraws;
	const uint64_t winSegs = m->statsSegments;
	const uint64_t winSkippedSegs = m->statsSkippedSegs;
	const uint64_t winDontCare = m->statsDontCareStores;
	const uint64_t winCopiesColor = m->statsCopiesColor;
	const uint64_t winCopiesDepth = m->statsCopiesDepth;
	const uint64_t winOutUploads = m->statsOutOfFrameUploads;
	const uint64_t winUploadWaits = m->statsUploadWaits;
	const uint64_t winRingOvf = m->statsRingOverflows;
	m->statsFrames = 0;
	m->statsDraws = 0;
	m->statsSegments = 0;
	m->statsSkippedSegs = 0;
	m->statsDontCareStores = 0;
	m->statsCopiesColor = 0;
	m->statsCopiesDepth = 0;
	m->statsOutOfFrameUploads = 0;
	m->statsUploadWaits = 0;
	m->statsRingOverflows = 0;
	m->statsWindowStart = now;

	q4m_trace_flush();

	os_unfair_lock_lock( &m->statsLock );
	const uint64_t shown = m->shown;
	const uint64_t dropped = m->dropped;
	const uint64_t late = m->late;
	m->shown = m->dropped = m->late = 0;
	const uint32_t flipN = m->flipCount;
	if ( flipN > 0 ) {
		memcpy( delays, m->flipDelay, flipN * sizeof( float ) );
	}
	const uint32_t gpuN = m->gpuSampleCount;
	if ( gpuN > 0 ) {
		memcpy( gpuMs, m->gpuSamples, gpuN * sizeof( float ) );
	}
	const double gpuSum = m->gpuSum;
	const double gpuWorst = m->gpuWorst;
	const uint32_t gpuCount = m->gpuCount;
	m->gpuSum = m->gpuWorst = 0.0;
	m->gpuCount = 0;
	m->gpuSampleCount = 0;
	m->flipCount = 0;
	os_unfair_lock_unlock( &m->statsLock );

	const uint64_t allocBytes = m->device ? (uint64_t)m->device.currentAllocatedSize : 0;
	const double gpuAvgMs = gpuCount ? ( gpuSum / (double)gpuCount * 1000.0 ) : 0.0;
	const double gpuWorstMs = gpuWorst * 1000.0;
	double gpuP99Ms = 0.0;
	if ( gpuN > 0 ) {
		qsort( gpuMs, gpuN, sizeof( float ), q4m_compare_floats );
		gpuP99Ms = (double)gpuMs[ (uint32_t)( (double)( gpuN - 1 ) * 0.99 ) ];
	}
	double flipP50Ms = 0.0;
	double flipP99Ms = 0.0;
	if ( flipN > 0 ) {
		qsort( delays, flipN, sizeof( float ), q4m_compare_floats );
		flipP50Ms = (double)delays[ flipN / 2 ] * 1000.0;
		flipP99Ms = (double)delays[ (uint32_t)( (double)( flipN - 1 ) * 0.99 ) ] * 1000.0;
	}

	if ( s_profile ) fprintf( stderr, "q4mp window last=%d frames=%llu\n",
		m->slotFrame[m->lastSubmittedSlot], (unsigned long long)frames );
	m->progSkip = Q4M_Programs_GetSkipCount();
	Q4M_LogPrintf(
		"q4m: stats frames=%llu fps=%.1f gpu_avg=%.2fms gpu_p99=%.2fms gpu_worst=%.2fms "
		"flip_p50=%.2fms flip_p99=%.2fms shown=%llu dropped=%llu late=%llu "
		"draws=%llu pso_after_frame1=%u prog_skip=%llu ring_hw=%llu ring_ovf=%llu alloc=%.2fMB (%llu) "
		"segs=%llu skip_segs=%llu dontcare=%llu copy_c=%llu copy_d=%llu oof_up=%llu up_wait=%llu scale=%d%% mfx=%llu mfx_new=%llu rt_new=%llu\n",
		(unsigned long long)frames,
		fps,
		gpuAvgMs,
		gpuP99Ms,
		gpuWorstMs,
		flipP50Ms,
		flipP99Ms,
		(unsigned long long)shown,
		(unsigned long long)dropped,
		(unsigned long long)late,
		(unsigned long long)winDraws,
		m->psoAfterFrame1,
		(unsigned long long)m->progSkip,
		(unsigned long long)m->ringHighWater,
		(unsigned long long)winRingOvf,
		(double)allocBytes / ( 1024.0 * 1024.0 ),
		(unsigned long long)allocBytes,
		(unsigned long long)winSegs,
		(unsigned long long)winSkippedSegs,
		(unsigned long long)winDontCare,
		(unsigned long long)winCopiesColor,
		(unsigned long long)winCopiesDepth,
		(unsigned long long)winOutUploads,
		(unsigned long long)winUploadWaits, m->sceneScale, (unsigned long long)m->statsMetalFX,
		(unsigned long long)m->statsScalerNew, (unsigned long long)m->statsTargetNew );
	m->statsScalerNew = 0;
	m->statsTargetNew = 0;
	m->statsMetalFX = 0;
}

static void *q4m_async_presenter_main( void *arg ) {
	Q4MRuntime *m = (__bridge Q4MRuntime *)arg;
	uint64_t shownSeq = 0;

	atomic_fetch_add( &g_q4m_active_presenter_threads, 1 );
	pthread_setname_np( "q4m present" );
	pthread_set_qos_class_self_np( QOS_CLASS_USER_INTERACTIVE, 0 );

	for ( ;; ) {
		@autoreleasepool {
			pthread_mutex_lock( &m->asyncLock );
			m->asyncBusy = NO;
			pthread_cond_broadcast( &m->asyncCond );
			while ( !m->asyncStop && ( m->asyncIdle || m->asyncSeq == shownSeq ) ) {
				pthread_cond_wait( &m->asyncCond, &m->asyncLock );
			}
			const BOOL stop = m->asyncStop;
			m->asyncBusy = !stop;
			pthread_mutex_unlock( &m->asyncLock );
			if ( stop ) {
				break;
			}

			if ( m->displaySync != 0 && m->layer ) {
				m->layer.displaySyncEnabled = NO;
				m->displaySync = 0;
			}

			if ( m->oneOnItsWay ) {
				double deadline = 0.0;
				BOOL stopping = NO;

				pthread_mutex_lock( &m->onWayLock );
				while ( !m->onWayStop && !m->onWayIdle && m->asyncComposited && m->asyncOnWay > 0 ) {
					const double now = CACurrentMediaTime();
					if ( deadline == 0.0 ) {
						deadline = now + 0.1;
					}
					const double rem = deadline - now;
					if ( rem <= 0.0 ) {
						break;
					}
					struct timespec ts;
					ts.tv_sec = (time_t)rem;
					ts.tv_nsec = (long)( ( rem - (double)ts.tv_sec ) * 1e9 );
					if ( ts.tv_nsec < 0 ) {
						ts.tv_nsec = 0;
					} else if ( ts.tv_nsec >= 1000000000L ) {
						ts.tv_sec += 1;
						ts.tv_nsec -= 1000000000L;
					}
					if ( pthread_cond_timedwait_relative_np( &m->onWayCond, &m->onWayLock, &ts ) == ETIMEDOUT ) {
						break;
					}
				}
				stopping = m->onWayStop || m->onWayIdle;
				pthread_mutex_unlock( &m->onWayLock );
				if ( stopping ) {
					continue;
				}
			}

			const double asked = CACurrentMediaTime();
			id<CAMetalDrawable> drawable = m->layer ? [m->layer nextDrawable] : nil;
			const double waitMs = ( CACurrentMediaTime() - asked ) * 1000.0;
			if ( !s_profile ) q4m_trace_line( "N %.6f %.3f\n", asked, waitMs );
			else if ( !drawable ) q4m_trace_line( "N %.6f %.3f -1\n", asked, waitMs );
			if ( !drawable ) {
				continue;
			}

			pthread_mutex_lock( &m->asyncLock );
			id<MTLTexture> source = m->asyncPresentTex;
			const uint64_t seq = m->asyncSeq;
			const double swapped = m->asyncSwapTime;
			const int frame = m->asyncFrame;
			if ( s_profile ) q4m_trace_line( "N %.6f %.3f %d\n", asked, waitMs, frame );
			id<MTLCommandBuffer> cb = nil;

			if ( m->asyncStop || m->asyncIdle || seq == shownSeq || !source ||
			     drawable.texture.width != source.width ||
			     drawable.texture.height != source.height ||
			     !( cb = [m->queue commandBuffer] ) ) {
				if ( !m->asyncStop && !m->asyncIdle && seq != shownSeq ) {
					shownSeq = seq;
				}
				pthread_mutex_unlock( &m->asyncLock );
				continue;
			}

			cb.label = @"q4m.present.async";
			id<MTLBlitCommandEncoder> blit = [cb blitCommandEncoder];
			if ( !blit ) {
				pthread_mutex_unlock( &m->asyncLock );
				continue;
			}
			[blit copyFromTexture:source
			          sourceSlice:0
			          sourceLevel:0
			         sourceOrigin:MTLOriginMake( 0, 0, 0 )
			           sourceSize:MTLSizeMake( source.width, source.height, 1 )
			            toTexture:drawable.texture
			     destinationSlice:0
			     destinationLevel:0
			    destinationOrigin:MTLOriginMake( 0, 0, 0 )];
			[blit endEncoding];

			const uintptr_t texId = (uintptr_t)(__bridge void *)drawable.texture;
			__weak Q4MRuntime *weakM = m;
			pthread_mutex_lock( &m->onWayLock );
			m->asyncOnWay++;
			pthread_mutex_unlock( &m->onWayLock );

			[drawable addPresentedHandler:^( id<MTLDrawable> flipped ) {
				Q4MRuntime *live = weakM;
				if ( !live ) {
					return;
				}
				const double presentedTime = flipped.presentedTime;
				const double period = q4m_effective_refresh_period( live );
				int compTrace = 0;
				if ( presentedTime > 0.0 ) {
					os_unfair_lock_lock( &live->statsLock );
					live->lastVblank = presentedTime;
					q4m_count_flip_locked( live, 't', swapped, presentedTime, 0.0, texId, 0.0, frame );
					os_unfair_lock_unlock( &live->statsLock );
				}
				pthread_mutex_lock( &live->onWayLock );
				if ( live->asyncOnWay > 0 ) {
					live->asyncOnWay--;
				}
				if ( presentedTime > 0.0 ) {
					const double took = presentedTime - swapped;
					if ( took > period * 2.2 ) {
						live->asyncFastFlips = 0;
						if ( ++live->asyncSlowFlips >= 3 && !live->asyncComposited ) {
							live->asyncComposited = YES;
							compTrace = 1;
						}
					} else if ( took < period * 1.4 ) {
						live->asyncSlowFlips = 0;
						if ( ++live->asyncFastFlips >= 12 && live->asyncComposited ) {
							live->asyncComposited = NO;
							compTrace = -1;
						}
					}
				}
				pthread_cond_broadcast( &live->onWayCond );
				pthread_mutex_unlock( &live->onWayLock );
				if ( compTrace != 0 ) {
					q4m_trace_line( "C %d %.6f\n", compTrace > 0 ? 1 : 0, presentedTime );
				}
			}];

			m->lastPresentCB = cb;
			[cb presentDrawable:drawable];
			[cb commit];
			pthread_mutex_unlock( &m->asyncLock );

			os_unfair_lock_lock( &m->statsLock );
			m->shown++;
			if ( seq > shownSeq + 1 ) {
				m->dropped += ( seq - shownSeq - 1 );
			}
			os_unfair_lock_unlock( &m->statsLock );
			shownSeq = seq;
		}
	}

	atomic_fetch_sub( &g_q4m_active_presenter_threads, 1 );
	return NULL;
}

void q4m_present_async_pause( Q4MRuntime *m ) {
	if ( !m ) {
		return;
	}
	pthread_mutex_lock( &m->onWayLock );
	m->onWayIdle = YES;
	pthread_cond_broadcast( &m->onWayCond );
	pthread_mutex_unlock( &m->onWayLock );

	pthread_mutex_lock( &m->asyncLock );
	if ( m->asyncStarted && !m->asyncIdle ) {
		m->asyncIdle = YES;
		pthread_cond_broadcast( &m->asyncCond );
		while ( m->asyncBusy ) {
			pthread_cond_wait( &m->asyncCond, &m->asyncLock );
		}
	}
	pthread_mutex_unlock( &m->asyncLock );
}

static bool q4m_frame_is_shown( Q4MRuntime *m, int interval, double now ) {
	const q4m_present_mode_t mode = m->presentMode;
	if ( interval > 0 || mode == Q4M_PRESENT_WAIT ) {
		return true;
	}

	os_unfair_lock_lock( &m->statsLock );
	const int inFlight = m->inFlight;
	const double lastVblank = m->lastVblank;
	const double margin = m->margin;
	os_unfair_lock_unlock( &m->statsLock );

	if ( inFlight >= ( mode == Q4M_PRESENT_TEAR ? 3 : 2 ) ) {
		if ( now - m->lastPresent < m->refresh * 2.0 ) {
			return false;
		}
		os_unfair_lock_lock( &m->statsLock );
		m->inFlight = 0;
		os_unfair_lock_unlock( &m->statsLock );
	}
	if ( mode == Q4M_PRESENT_TEAR ) {
		return true;
	}

	const double lead = q4m_present_lead( m, margin );
	if ( lastVblank <= 0.0 || now - lastVblank > 1.0 ) {
		return ( now - m->lastPresent ) >= ( m->refresh * 0.95 );
	}

	const double next = lastVblank + ceil( ( now + lead - lastVblank ) / m->refresh ) * m->refresh;
	if ( next - m->targetVblank < m->refresh * 0.5 ) {
		return false;
	}
	if ( m->frameTime > 0.0 && now + m->frameTime <= next - lead ) {
		return false;
	}
	m->targetVblank = next;
	return true;
}

static bool q4m_present_direct( Q4MRuntime *m, uint32_t slot, int interval, double now ) {
	os_unfair_lock_lock( &m->statsLock );
	const double lastVblank = m->lastVblank;
	os_unfair_lock_unlock( &m->statsLock );

	const bool sync = ( interval > 0 || m->presentMode == Q4M_PRESENT_MAILBOX );
	const bool aimed = ( interval == 0 && m->presentMode == Q4M_PRESENT_MAILBOX && lastVblank > 0.0 );
	const double target = m->targetVblank;
	const double refresh = m->refresh;
	id<MTLTexture> source = ( slot < Q4M_FRAME_SLOTS ) ? m->slotPresentTex[ slot ] : nil;

	if ( !m->layer || !source ) {
		return false;
	}

	if ( m->displaySync != (int)sync ) {
		m->layer.displaySyncEnabled = sync ? YES : NO;
		m->displaySync = (int)sync;
	}

	const double asked = CACurrentMediaTime();
	id<CAMetalDrawable> drawable = [m->layer nextDrawable];
	q4m_trace_line( "W %.6f %.3f\n", now, ( CACurrentMediaTime() - asked ) * 1000.0 );
	if ( !drawable ) {
		return false;
	}
	if ( drawable.texture.width != source.width || drawable.texture.height != source.height ) {
		return false;
	}

	id<MTLCommandBuffer> cb = [m->queue commandBuffer];
	if ( !cb ) {
		return false;
	}
	const int frame = m->slotFrame[ slot ];
	cb.label = @"q4m.present.sync";

	id<MTLBlitCommandEncoder> blit = [cb blitCommandEncoder];
	if ( !blit ) {
		return false;
	}
	[blit copyFromTexture:source
	          sourceSlice:0
	          sourceLevel:0
	         sourceOrigin:MTLOriginMake( 0, 0, 0 )
	           sourceSize:MTLSizeMake( source.width, source.height, 1 )
	            toTexture:drawable.texture
	     destinationSlice:0
	     destinationLevel:0
	    destinationOrigin:MTLOriginMake( 0, 0, 0 )];
	[blit endEncoding];

	os_unfair_lock_lock( &m->statsLock );
	m->inFlight++;
	os_unfair_lock_unlock( &m->statsLock );

	const uintptr_t texId = (uintptr_t)(__bridge void *)drawable.texture;
	__weak Q4MRuntime *weakM = m;
	[drawable addPresentedHandler:^( id<MTLDrawable> flipped ) {
		Q4MRuntime *live = weakM;
		if ( !live ) {
			return;
		}
		os_unfair_lock_lock( &live->statsLock );
		if ( live->inFlight > 0 ) {
			live->inFlight--;
		}
		if ( flipped.presentedTime > 0.0 ) {
			live->lastVblank = flipped.presentedTime;
			q4m_count_flip_locked( live, sync ? 's' : 't', now, flipped.presentedTime, 0.0, texId, 0.0, frame );
			if ( aimed ) {
				double margin = live->margin > 0.0 ? live->margin : Q4M_MARGIN_START;
				if ( flipped.presentedTime - target > refresh * 0.5 ) {
					live->late++;
					margin += 0.0005;
				} else {
					margin -= 0.00001;
				}
				live->margin = margin < Q4M_MARGIN_MIN ? Q4M_MARGIN_MIN
				             : margin > Q4M_MARGIN_MAX ? Q4M_MARGIN_MAX
				                                       : margin;
			}
		}
		os_unfair_lock_unlock( &live->statsLock );
	}];

	pthread_mutex_lock( &m->asyncLock );
	m->lastPresentCB = cb;
	[cb presentDrawable:drawable];
	[cb commit];
	pthread_mutex_unlock( &m->asyncLock );

	m->lastPresent = now;
	return true;
}

void q4m_present_init( Q4MRuntime *m ) {
	const char *oneEnv = getenv( "Q4M_ONE_ON_ITS_WAY" );
	m->presentMode = q4m_parse_present_mode();
	m->oneOnItsWay = ( oneEnv && *oneEnv ) ? ( oneEnv[ 0 ] != '0' ) : YES;
	m->displayID = kCGNullDirectDisplay;
	m->lastDisplayCheck = 0.0;
	m->statsInterval = (uint64_t)Q4M_StatsInterval();
	m->statsFrames = 0;
	m->statsWindowStart = CACurrentMediaTime();

	if ( !m->offscreen && m->layer ) {
		q4m_present_sync_display( m );
		m->lastDisplayCheck = m->statsWindowStart;
	} else {
		os_unfair_lock_lock( &m->statsLock );
		m->refresh = q4m_display_refresh( CGMainDisplayID() );
		os_unfair_lock_unlock( &m->statsLock );
	}
}

void q4m_present_shutdown( Q4MRuntime *m ) {
	if ( !m ) {
		return;
	}

	pthread_mutex_lock( &m->onWayLock );
	m->onWayStop = YES;
	m->onWayIdle = YES;
	pthread_cond_broadcast( &m->onWayCond );
	pthread_mutex_unlock( &m->onWayLock );

	pthread_mutex_lock( &m->asyncLock );
	const BOOL started = m->asyncStarted;
	const pthread_t tid = m->asyncThread;
	m->asyncStop = YES;
	m->asyncIdle = YES;
	pthread_cond_broadcast( &m->asyncCond );
	pthread_mutex_unlock( &m->asyncLock );

	if ( started ) {
		pthread_join( tid, NULL );
		pthread_mutex_lock( &m->asyncLock );
		m->asyncStarted = NO;
		pthread_mutex_unlock( &m->asyncLock );
	}

	q4m_display_clock_stop();
}

struct VideoSlot {
	id<MTLBuffer> pixels;
	id<MTLCommandBuffer> copy;
	long long tag;
	int width;
	int height;
};

static VideoSlot videoSlots[Q4M_FRAME_SLOTS];
static unsigned videoHead, videoCount;
static bool videoRequested;

bool RB_RequestVideoFrame( long long tag ) {
	if ( videoCount == Q4M_FRAME_SLOTS || !g_q4m ) {
		return false;
	}
	videoSlots[( videoHead + videoCount ) % Q4M_FRAME_SLOTS].tag = tag;
	videoRequested = true;
	return true;
}

void RB_QueueVideoFrame() {
	if ( !videoRequested ) {
		return;
	}
	videoRequested = false;
	Q4MRuntime *m = g_q4m;
	VideoSlot &slot = videoSlots[( videoHead + videoCount ) % Q4M_FRAME_SLOTS];
	id<MTLTexture> source = m->slotPresentTex[m->lastSubmittedSlot];
	if ( !source || source.pixelFormat != MTLPixelFormatBGRA8Unorm ) {
		return;
	}
	const NSUInteger stride = source.width * 4;
	const NSUInteger size = stride * source.height;
	if ( slot.pixels.length != size ) {
		slot.pixels = [m->device newBufferWithLength:size options:MTLResourceStorageModeShared];
	}
	if ( !slot.pixels ) {
		return;
	}
	id<MTLCommandBuffer> cb = [m->queue commandBuffer];
	id<MTLBlitCommandEncoder> blit = [cb blitCommandEncoder];
	if ( !blit ) {
		return;
	}
	blit.label = @"q4m.video";
	[blit copyFromTexture:source sourceSlice:0 sourceLevel:0
	             sourceOrigin:MTLOriginMake( 0, 0, 0 )
	               sourceSize:MTLSizeMake( source.width, source.height, 1 )
	                 toBuffer:slot.pixels destinationOffset:0
	   destinationBytesPerRow:stride destinationBytesPerImage:size];
	[blit endEncoding];
	[cb commit];
	slot.copy = cb;
	slot.width = (int)source.width;
	slot.height = (int)source.height;
	videoCount++;
}

void RB_ReleaseVideoFrame() {
	if ( videoCount ) {
		videoSlots[videoHead].copy = nil;
		videoHead = ( videoHead + 1 ) % Q4M_FRAME_SLOTS;
		videoCount--;
	}
}

int Q4M_PollVideoFrame( const uint8_t *&pixels, int &width, int &height, long long &tag, bool wait ) {
	if ( !videoCount ) {
		return -1;
	}
	VideoSlot &slot = videoSlots[videoHead];
	if ( wait ) {
		[slot.copy waitUntilCompleted];
	}
	const MTLCommandBufferStatus status = slot.copy.status;
	if ( status == MTLCommandBufferStatusError ) {
		fprintf( stderr, "q4m.video: %s\n", slot.copy.error.localizedDescription.UTF8String ?: "unknown" );
		RB_ReleaseVideoFrame();
		return -1;
	}
	if ( status != MTLCommandBufferStatusCompleted ) {
		return 0;
	}
	pixels = static_cast<const uint8_t *>( slot.pixels.contents );
	width = slot.width;
	height = slot.height;
	tag = slot.tag;
	return 1;
}

void RB_ShutdownVideoCapture() {
	videoRequested = false;
	for ( VideoSlot &slot : videoSlots ) {
		[slot.copy waitUntilCompleted];
		slot = {};
	}
	videoHead = videoCount = 0;
}

void q4m_present_frame( Q4MRuntime *m, int swapInterval ) {
	if ( !m ) {
		return;
	}

	@autoreleasepool {
		RB_QueueVideoFrame();
		const double now = CACurrentMediaTime();
		const int interval = swapInterval > 0 ? swapInterval : 0;
		const uint32_t slot = m->lastSubmittedSlot;
		const double swapTime = ( ( m->offscreen || !m->layer ) && m->slotSubmitTime[ slot ] > 0.0 )
			? m->slotSubmitTime[ slot ]
			: now;

		q4m_trace_line( s_profile ? "S %.6f %d %d %d\n" : "S %.6f %d %d\n", swapTime, interval, (int)m->presentMode, m->slotFrame[ slot ] );

		if ( m->lastSwap > 0.0 ) {
			const double dt = now - m->lastSwap;
			if ( dt > 0.0 && dt < 0.1 ) {
				m->frameTime = ( m->frameTime > 0.0 ) ? ( m->frameTime * 0.9 + dt * 0.1 ) : dt;
			}
		}
		m->lastSwap = now;

		if ( !m->offscreen && m->layer ) {
			if ( now - m->lastDisplayCheck >= 1.0 ) {
				m->lastDisplayCheck = now;
				q4m_present_sync_display( m );
			}
			BOOL useAsync = ( interval == 0 && m->presentMode == Q4M_PRESENT_ASYNC ) ? YES : NO;
			if ( useAsync ) {
				BOOL asyncOk = YES;
				pthread_mutex_lock( &m->onWayLock );
				m->onWayIdle = NO;
				pthread_mutex_unlock( &m->onWayLock );

				pthread_mutex_lock( &m->asyncLock );
				m->asyncPresentTex = ( slot < Q4M_FRAME_SLOTS ) ? m->slotPresentTex[ slot ] : nil;
				m->asyncFrame = m->slotFrame[ slot ];
				m->asyncSwapTime = now;
				m->asyncSeq++;
				m->asyncIdle = NO;
				if ( !m->asyncStarted ) {
					if ( pthread_create( &m->asyncThread, NULL, q4m_async_presenter_main, (__bridge void *)m ) == 0 ) {
						m->asyncStarted = YES;
					} else {
						Q4M_LogWarning( "q4m: failed to spawn async presenter thread; falling back to tear mode" );
						m->presentMode = Q4M_PRESENT_TEAR;
						m->asyncIdle = YES;
						asyncOk = NO;
					}
				}
				if ( asyncOk ) {
					pthread_cond_broadcast( &m->asyncCond );
				}
				pthread_mutex_unlock( &m->asyncLock );
				if ( !asyncOk ) {
					useAsync = NO;
				}
			}
			if ( !useAsync ) {
				q4m_present_async_pause( m );
				if ( q4m_frame_is_shown( m, interval, now ) && q4m_present_direct( m, slot, interval, now ) ) {
					os_unfair_lock_lock( &m->statsLock );
					m->shown++;
					os_unfair_lock_unlock( &m->statsLock );
				} else {
					os_unfair_lock_lock( &m->statsLock );
					m->dropped++;
					os_unfair_lock_unlock( &m->statsLock );
				}
			}
		} else {
			os_unfair_lock_lock( &m->statsLock );
			m->shown++;
			os_unfair_lock_unlock( &m->statsLock );
		}

		m->statsFrames++;
		q4m_present_log_stats_if_due( m, NO );
	}
}

#endif /* OPENQ4_RENDERER_MTL_MODULE */
