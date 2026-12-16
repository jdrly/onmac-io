#import <CoreVideo/CVDisplayLink.h>
#include "mtl_local.h"

#define MTL_MARGIN_START 0.002
#define MTL_MARGIN_MIN   0.0005
#define MTL_MARGIN_MAX   0.008

@protocol MtlLayerViewProxy <NSObject>
@optional
- (id)window;
- (id)screen;
- (NSDictionary *)deviceDescription;
@end

static atomic_int g_mtl_active_presenter_threads = 0;

int mtl_present_active_thread_count( void ) {
	return atomic_load( &g_mtl_active_presenter_threads );
}

static FILE           *s_trace_file = NULL;
static int             s_trace_opened = 0;
static int             s_trace_ever_opened = 0;
static os_unfair_lock  s_trace_lock = OS_UNFAIR_LOCK_INIT;

void mtl_trace_line( const char *format, ... ) {
	va_list args;

	os_unfair_lock_lock( &s_trace_lock );
	if ( !s_trace_opened ) {
		const char *path = getenv( "QLM_FLIP_TRACE" );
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

void mtl_trace_flush( void ) {
	os_unfair_lock_lock( &s_trace_lock );
	if ( s_trace_file ) {
		fflush( s_trace_file );
	}
	os_unfair_lock_unlock( &s_trace_lock );
}

void mtl_trace_close( void ) {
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
static CVReturn mtl_display_link_fired( CVDisplayLinkRef link, const CVTimeStamp *now,
                                        const CVTimeStamp *output, CVOptionFlags flagsIn,
                                        CVOptionFlags *flagsOut, void *context ) {
	static mach_timebase_info_data_t timebase;
	double period;
	double nowSec, outSec;

	(void)flagsIn;
	(void)flagsOut;
	(void)context;

	if ( !timebase.denom ) {
		mach_timebase_info( &timebase );
	}
	period = CVDisplayLinkGetActualOutputVideoRefreshPeriod( link );
	nowSec = (double)now->hostTime * (double)timebase.numer / (double)timebase.denom * 1e-9;
	outSec = (double)output->hostTime * (double)timebase.numer / (double)timebase.denom * 1e-9;

	mtl_trace_line( "L %.6f %.6f %.6f\n", nowSec, outSec, period );

	os_unfair_lock_lock( &s_display_clock.lock );
	s_display_clock.vsync = outSec;
	if ( period > 0.001 && period < 0.1 ) {
		s_display_clock.period = period;
	}
	os_unfair_lock_unlock( &s_display_clock.lock );
	return kCVReturnSuccess;
}

static CGDirectDisplayID mtl_layer_display_id( CAMetalLayer *layer ) {
	CALayer *cur = layer;

	for ( int depth = 0; cur && depth < 4; depth++ ) {
		id delegate = cur.delegate;
		if ( delegate && [delegate respondsToSelector:@selector(window)] ) {
			id win = [(id<MtlLayerViewProxy>)delegate window];
			if ( win && [win respondsToSelector:@selector(screen)] ) {
				id screen = [(id<MtlLayerViewProxy>)win screen];
				if ( screen && [screen respondsToSelector:@selector(deviceDescription)] ) {
					NSDictionary *desc = [(id<MtlLayerViewProxy>)screen deviceDescription];
					if ( [desc isKindOfClass:[NSDictionary class]] ) {
						id num = [desc objectForKey:@"NSScreenNumber"];
						if ( [num isKindOfClass:[NSNumber class]] ) {
							CGDirectDisplayID did = (CGDirectDisplayID)[(NSNumber *)num unsignedIntValue];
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

static void mtl_display_clock_start( CGDirectDisplayID did ) {
	CVDisplayLinkRef link = NULL;
	CGDirectDisplayID target = ( did != kCGNullDirectDisplay ) ? did : CGMainDisplayID();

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
		ri.Printf( PRINT_DEVELOPER, "renderermtl: CVDisplayLink unavailable (headless or virtual display)\n" );
		return;
	}
	if ( CVDisplayLinkSetOutputCallback( link, mtl_display_link_fired, NULL ) != kCVReturnSuccess ||
	     CVDisplayLinkStart( link ) != kCVReturnSuccess ) {
		CVDisplayLinkRelease( link );
		ri.Printf( PRINT_DEVELOPER, "renderermtl: CVDisplayLink failed to start\n" );
		return;
	}

	os_unfair_lock_lock( &s_display_clock.lock );
	s_display_clock.link = link;
	os_unfair_lock_unlock( &s_display_clock.lock );
}

static void mtl_display_clock_stop( void ) {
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

static bool mtl_display_vsync( double *vsync, double *period ) {
	os_unfair_lock_lock( &s_display_clock.lock );
	*vsync = s_display_clock.vsync;
	*period = s_display_clock.period;
	os_unfair_lock_unlock( &s_display_clock.lock );
	return *vsync > 0.0 && *period > 0.0;
}

static double mtl_clamp_refresh_period( double period ) {
	if ( period < ( 1.0 / 500.0 ) ) {
		return 1.0 / 500.0;
	}
	if ( period > ( 1.0 / 24.0 ) ) {
		return 1.0 / 24.0;
	}
	return period;
}

static double mtl_display_refresh( CGDirectDisplayID did ) {
	CGDirectDisplayID target = ( did != kCGNullDirectDisplay ) ? did : CGMainDisplayID();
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

static double mtl_effective_refresh_period( MtlRuntime *m ) {
	double vsync = 0.0, period = 0.0;

	if ( mtl_display_vsync( &vsync, &period ) && period > 0.0 ) {
		return mtl_clamp_refresh_period( period );
	}
	os_unfair_lock_lock( &m->statsLock );
	period = m->refresh;
	os_unfair_lock_unlock( &m->statsLock );
	if ( period <= 0.0 ) {
		period = 1.0 / 60.0;
	}
	return mtl_clamp_refresh_period( period );
}

void mtl_present_sync_display( MtlRuntime *m ) {
	if ( !m || m->offscreen || !m->layer ) {
		return;
	}
	CGDirectDisplayID did = mtl_layer_display_id( m->layer );
	if ( did == m->displayID ) {
		return;
	}
	double refresh = mtl_display_refresh( did );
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

	mtl_display_clock_stop();
	mtl_display_clock_start( did );
}

static mtl_present_mode_t mtl_parse_present_mode( void ) {
	const char *value = getenv( "QLM_PRESENT" );

	if ( value && *value ) {
		if ( strcmp( value, "tear" ) == 0 ) {
			return MTL_PRESENT_TEAR;
		}
		if ( strcmp( value, "mailbox" ) == 0 ) {
			return MTL_PRESENT_MAILBOX;
		}
		if ( strcmp( value, "wait" ) == 0 ) {
			return MTL_PRESENT_WAIT;
		}
		if ( strcmp( value, "async" ) == 0 ) {
			return MTL_PRESENT_ASYNC;
		}
	}
	return MTL_PRESENT_ASYNC;
}

static double mtl_parse_fixed_lead( void ) {
	const char *value = getenv( "QLM_PRESENT_LEAD" );
	double lead = value ? ( atof( value ) / 1000.0 ) : 0.0;

	if ( lead < 0.0 || lead > 0.1 ) {
		lead = 0.0;
	}
	return lead;
}

static double mtl_present_lead( MtlRuntime *m, double margin ) {
	if ( m->fixedLead > 0.0 ) {
		return m->fixedLead;
	}
	return m->refresh + ( margin > 0.0 ? margin : MTL_MARGIN_START );
}

static void mtl_count_flip_locked( MtlRuntime *m, char kind, double presented, double flipped,
                                   double target, uintptr_t drawableId, double returned ) {
	double vsync = 0.0, period = 0.0;
	double reported = CACurrentMediaTime();

	mtl_trace_line( "F %c %.6f %.6f %.6f %.6f %lx %.6f\n",
		kind, presented, flipped, reported, target,
		(unsigned long)drawableId, returned );

	if ( m->flipCount < MTL_FLIP_SAMPLES ) {
		m->flipDelay[m->flipCount] = (float)( flipped - presented );
		m->flipReport[m->flipCount] = (float)( reported - flipped );
		m->flipCount++;
	}
	if ( mtl_display_vsync( &vsync, &period ) ) {
		double phase = fmod( flipped - vsync, period ) / period;
		int bin;
		if ( phase < 0.0 ) {
			phase += 1.0;
		}
		bin = (int)( phase * 10.0 );
		if ( bin < 0 ) {
			bin = 0;
		} else if ( bin > 9 ) {
			bin = 9;
		}
		m->flipPhase[bin]++;
		m->phaseCos += cos( 2.0 * M_PI * phase );
		m->phaseSin += sin( 2.0 * M_PI * phase );
		m->phaseCount++;
	}
}

void mtl_present_record_gpu_time( MtlRuntime *m, double gpuSec ) {
	if ( !m || gpuSec <= 0.0 ) {
		return;
	}
	os_unfair_lock_lock( &m->statsLock );
	m->gpuSum += gpuSec;
	if ( gpuSec > m->gpuWorst ) {
		m->gpuWorst = gpuSec;
	}
	m->gpuCount++;
	if ( m->gpuSampleCount < MTL_FLIP_SAMPLES ) {
		m->gpuSamples[m->gpuSampleCount++] = (float)( gpuSec * 1000.0 );
	}
	os_unfair_lock_unlock( &m->statsLock );
}

void mtl_present_record_present_gpu_time( MtlRuntime *m, double gpuSec ) {
	if ( !m || gpuSec <= 0.0 ) {
		return;
	}
	os_unfair_lock_lock( &m->statsLock );
	m->presentGpuSum += gpuSec;
	if ( gpuSec > m->presentGpuWorst ) {
		m->presentGpuWorst = gpuSec;
	}
	m->presentGpuCount++;
	os_unfair_lock_unlock( &m->statsLock );
}

void mtl_present_record_submit_time( MtlRuntime *m, double submitSec ) {
	if ( !m || submitSec <= 0.0 ) {
		return;
	}
	os_unfair_lock_lock( &m->statsLock );
	m->submitSum += submitSec;
	m->submitCount++;
	if ( m->submitSampleCount < MTL_FLIP_SAMPLES ) {
		m->submitSamples[m->submitSampleCount++] = (float)( submitSec * 1000.0 );
	}
	os_unfair_lock_unlock( &m->statsLock );
}

void mtl_present_notify_offscreen_complete( MtlRuntime *m, double swapped, uintptr_t texId ) {
	double now;

	if ( !m ) {
		return;
	}
	now = CACurrentMediaTime();
	if ( now <= swapped ) {
		now = swapped + 1e-6;
	}
	os_unfair_lock_lock( &m->statsLock );
	mtl_count_flip_locked( m, 't', swapped, now, 0.0, texId, 0.0 );
	os_unfair_lock_unlock( &m->statsLock );
}

static int mtl_compare_floats( const void *a, const void *b ) {
	float x = *(const float *)a;
	float y = *(const float *)b;
	return ( x < y ) ? -1 : ( x > y ) ? 1 : 0;
}

void mtl_present_log_stats_if_due( MtlRuntime *m, BOOL force ) {
	float delays[MTL_FLIP_SAMPLES];
	float reports[MTL_FLIP_SAMPLES];
	float gpuMs[MTL_FLIP_SAMPLES];
	float frameMs[MTL_FLIP_SAMPLES];
	float submitMs[MTL_FLIP_SAMPLES];
	uint32_t phase[10];
	uint32_t n, phases, gpuCount, gpuN, presentGpuCount, frameN, submitN, submitCount;
	double phaseCos, phaseSin, gpuSum, gpuWorst, presentGpuSum, presentGpuWorst, submitSum;
	uint64_t shown, dropped, late, frames;
	uint64_t winDraws, winVboDraws, winVboIboDraws, winVboIndices;
	double now, elapsed, fps;
	uint64_t allocBytes;

	if ( !m || m->statsInterval == 0 ) {
		return;
	}
	if ( !force && m->statsFrames < m->statsInterval ) {
		return;
	}
	if ( force && m->statsFrames == 0 ) {
		return;
	}

	now = CACurrentMediaTime();
	frames = m->statsFrames;
	elapsed = now - m->statsWindowStart;
	fps = ( elapsed > 1e-6 ) ? ( (double)frames / elapsed ) : 0.0;
	m->statsFrames = 0;
	m->statsWindowStart = now;
	winDraws = m->statsDraws;
	winVboDraws = m->statsVboDraws;
	winVboIboDraws = m->statsVboIboDraws;
	winVboIndices = m->statsVboIndices;
	m->statsDraws = m->statsVboDraws = m->statsVboIboDraws = m->statsVboIndices = 0;

	mtl_trace_flush();

	os_unfair_lock_lock( &m->statsLock );
	shown = m->shown;
	dropped = m->dropped;
	late = m->late;
	m->shown = m->dropped = m->late = 0;
	n = m->flipCount;
	if ( n > 0 ) {
		memcpy( delays, m->flipDelay, n * sizeof( float ) );
		memcpy( reports, m->flipReport, n * sizeof( float ) );
	}
	gpuN = m->gpuSampleCount;
	if ( gpuN > 0 ) {
		memcpy( gpuMs, m->gpuSamples, gpuN * sizeof( float ) );
	}
	frameN = m->frameSampleCount;
	if ( frameN > 0 ) {
		memcpy( frameMs, m->frameSamples, frameN * sizeof( float ) );
	}
	submitN = m->submitSampleCount;
	if ( submitN > 0 ) {
		memcpy( submitMs, m->submitSamples, submitN * sizeof( float ) );
	}
	memcpy( phase, m->flipPhase, sizeof( phase ) );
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
	memset( m->flipPhase, 0, sizeof( m->flipPhase ) );
	os_unfair_lock_unlock( &m->statsLock );

	allocBytes = m->device ? (uint64_t)m->device.currentAllocatedSize : 0;

	double gpuAvgMs = gpuCount ? ( gpuSum / (double)gpuCount * 1000.0 ) : 0.0;
	double gpuWorstMs = gpuWorst * 1000.0;
	double presentGpuAvgMs = presentGpuCount ? ( presentGpuSum / (double)presentGpuCount * 1000.0 ) : 0.0;
	double presentGpuWorstMs = presentGpuWorst * 1000.0;
	double gpuP99Ms = 0.0;
	if ( gpuN > 0 ) {
		qsort( gpuMs, gpuN, sizeof( float ), mtl_compare_floats );
		gpuP99Ms = (double)gpuMs[(uint32_t)( (double)( gpuN - 1 ) * 0.99 )];
	}
	double frameP50Ms = 0.0, frameP99Ms = 0.0;
	if ( frameN > 0 ) {
		qsort( frameMs, frameN, sizeof( float ), mtl_compare_floats );
		frameP50Ms = (double)frameMs[frameN / 2];
		frameP99Ms = (double)frameMs[(uint32_t)( (double)( frameN - 1 ) * 0.99 )];
	}
	double submitAvgMs = submitCount ? ( submitSum / (double)submitCount * 1000.0 ) : 0.0;
	double submitP99Ms = 0.0;
	if ( submitN > 0 ) {
		qsort( submitMs, submitN, sizeof( float ), mtl_compare_floats );
		submitP99Ms = (double)submitMs[(uint32_t)( (double)( submitN - 1 ) * 0.99 )];
	}
	double p50Ms = 0.0, p99Ms = 0.0;
	if ( n > 0 ) {
		qsort( delays, n, sizeof( float ), mtl_compare_floats );
		qsort( reports, n, sizeof( float ), mtl_compare_floats );
		p50Ms = (double)delays[n / 2] * 1000.0;
		p99Ms = (double)delays[(uint32_t)( (double)( n - 1 ) * 0.99 )] * 1000.0;
	}

	double vsync = 0.0, period = 0.0;
	double meanMs = 0.0, togetherPct = 0.0;
	mtl_display_vsync( &vsync, &period );
	if ( phases > 0 ) {
		double mean = atan2( phaseSin, phaseCos ) / ( 2.0 * M_PI );
		if ( mean < -0.25 ) {
			mean += 1.0;
		}
		meanMs = mean * period * 1000.0;
		togetherPct = sqrt( phaseCos * phaseCos + phaseSin * phaseSin ) / (double)phases * 100.0;
	}

	ri.Printf( PRINT_ALL,
		"renderermtl: stats frames=%llu fps=%.1f gpu_avg=%.2fms gpu_p99=%.2fms gpu_worst=%.2fms "
		"flip_p50=%.2fms flip_p99=%.2fms shown=%llu dropped=%llu late=%llu "
		"phase=%.2fms/%.0f%% [%u %u %u %u %u %u %u %u %u %u] alloc=%.2fMB (%llu) "
		"draws=%llu vbo_draws=%llu vbo_ibo_draws=%llu vbo_idx=%llu vbo_bytes=%u "
		"frame_p50=%.2fms frame_p99=%.2fms submit_avg=%.2fms submit_p99=%.2fms "
		"present_gpu_avg=%.2fms present_gpu_worst=%.2fms\n",
		(unsigned long long)frames, fps, gpuAvgMs, gpuP99Ms, gpuWorstMs,
		p50Ms, p99Ms,
		(unsigned long long)shown, (unsigned long long)dropped, (unsigned long long)late,
		meanMs, togetherPct,
		phase[0], phase[1], phase[2], phase[3], phase[4],
		phase[5], phase[6], phase[7], phase[8], phase[9],
		(double)allocBytes / ( 1024.0 * 1024.0 ),
		(unsigned long long)allocBytes,
		(unsigned long long)winDraws,
		(unsigned long long)winVboDraws,
		(unsigned long long)winVboIboDraws,
		(unsigned long long)winVboIndices,
		(unsigned int)m->vboBytes,
		frameP50Ms, frameP99Ms, submitAvgMs, submitP99Ms,
		presentGpuAvgMs, presentGpuWorstMs );
}

BOOL mtl_use_letterbox( void ) {
	if ( !r_renderScale ) {
		return NO;
	}
	return ( r_renderScale->integer == 2 || r_renderScale->integer == 4 ) ? YES : NO;
}

BOOL mtl_use_nearest_scale( void ) {
	if ( !r_renderScale ) {
		return NO;
	}
	return ( r_renderScale->integer == 1 || r_renderScale->integer == 2 ) ? YES : NO;
}

static void *mtl_async_presenter_main( void *arg ) {
	MtlRuntime *m = (__bridge MtlRuntime *)arg;
	uint64_t shownSeq = 0;

	atomic_fetch_add( &g_mtl_active_presenter_threads, 1 );
	pthread_setname_np( "qlm present" );
	pthread_set_qos_class_self_np( QOS_CLASS_USER_INTERACTIVE, 0 );

	for ( ;; ) {
		@autoreleasepool {
			id<CAMetalDrawable> drawable;
			id<MTLCommandBuffer> cb;
			id<MTLBlitCommandEncoder> blit;
			id<MTLTexture> source;
			uint64_t seq;
			double asked, swapped;
			BOOL stop;
			uintptr_t texId;

			pthread_mutex_lock( &m->asyncLock );
			m->asyncBusy = NO;
			pthread_cond_broadcast( &m->asyncCond );
			while ( !m->asyncStop && ( m->asyncIdle || m->asyncSeq == shownSeq ) ) {
				pthread_cond_wait( &m->asyncCond, &m->asyncLock );
			}
			stop = m->asyncStop;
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
				BOOL stopping;

				pthread_mutex_lock( &m->onWayLock );
				while ( !m->onWayStop && !m->onWayIdle && m->asyncComposited && m->asyncOnWay > 0 ) {
					double now = CACurrentMediaTime();
					if ( deadline == 0.0 ) {
						deadline = now + 0.1;
					}
					double rem = deadline - now;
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

			asked = CACurrentMediaTime();
			drawable = m->layer ? [m->layer nextDrawable] : nil;
			mtl_trace_line( "N %.6f %.3f\n", asked, ( CACurrentMediaTime() - asked ) * 1000.0 );
			if ( !drawable ) {
				continue;
			}

			pthread_mutex_lock( &m->asyncLock );
			while ( !m->asyncStop && !m->asyncIdle && m->asyncPartial ) {
				pthread_cond_wait( &m->asyncCond, &m->asyncLock );
			}
			source = m->asyncPresentTex;
			seq = m->asyncSeq;
			swapped = m->asyncSwapTime;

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

			cb.label = @"qlm.present.async";
			blit = [cb blitCommandEncoder];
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

			texId = (uintptr_t)(__bridge void *)drawable.texture;
			__weak MtlRuntime *weakM = m;
			[cb addCompletedHandler:^( id<MTLCommandBuffer> completed ) {
				MtlRuntime *live = weakM;
				double gpu = completed.GPUEndTime - completed.GPUStartTime;
				if ( live && gpu > 0.0 ) {
					mtl_present_record_present_gpu_time( live, gpu );
				}
			}];
			pthread_mutex_lock( &m->onWayLock );
			m->asyncOnWay++;
			pthread_mutex_unlock( &m->onWayLock );

			[drawable addPresentedHandler:^( id<MTLDrawable> flipped ) {
				MtlRuntime *live = weakM;
				if ( !live ) {
					return;
				}
				double presentedTime = flipped.presentedTime;
				double period = mtl_effective_refresh_period( live );
				int compTrace = 0;
				if ( presentedTime > 0.0 ) {
					os_unfair_lock_lock( &live->statsLock );
					live->lastVblank = presentedTime;
					mtl_count_flip_locked( live, 't', swapped, presentedTime, 0.0, texId, 0.0 );
					os_unfair_lock_unlock( &live->statsLock );
				}
				pthread_mutex_lock( &live->onWayLock );
				if ( live->asyncOnWay > 0 ) {
					live->asyncOnWay--;
				}
				if ( presentedTime > 0.0 ) {
					double took = presentedTime - swapped;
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
					mtl_trace_line( "C %d %.6f\n", compTrace > 0 ? 1 : 0, presentedTime );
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

	atomic_fetch_sub( &g_mtl_active_presenter_threads, 1 );
	return NULL;
}

void mtl_present_async_pause( MtlRuntime *m ) {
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

static bool mtl_frame_is_shown( MtlRuntime *m, int interval, double now ) {
	mtl_present_mode_t mode = m->presentMode;
	int inFlight;
	double lastVblank, margin, lead, next;

	if ( interval > 0 || mode == MTL_PRESENT_WAIT ) {
		return true;
	}

	os_unfair_lock_lock( &m->statsLock );
	inFlight = m->inFlight;
	lastVblank = m->lastVblank;
	margin = m->margin;
	os_unfair_lock_unlock( &m->statsLock );

	if ( inFlight >= ( mode == MTL_PRESENT_TEAR ? 3 : 2 ) ) {
		if ( now - m->lastPresent < m->refresh * 2.0 ) {
			return false;
		}
		os_unfair_lock_lock( &m->statsLock );
		m->inFlight = 0;
		os_unfair_lock_unlock( &m->statsLock );
	}
	if ( mode == MTL_PRESENT_TEAR ) {
		return true;
	}

	lead = mtl_present_lead( m, margin );
	if ( lastVblank <= 0.0 || now - lastVblank > 1.0 ) {
		return ( now - m->lastPresent ) >= ( m->refresh * 0.95 );
	}

	next = lastVblank + ceil( ( now + lead - lastVblank ) / m->refresh ) * m->refresh;
	if ( next - m->targetVblank < m->refresh * 0.5 ) {
		return false;
	}
	if ( m->frameTime > 0.0 && now + m->frameTime <= next - lead ) {
		return false;
	}
	m->targetVblank = next;
	return true;
}

static void mtl_present_direct( MtlRuntime *m, uint32_t slot, int interval, double now ) {
	double lastVblank;
	os_unfair_lock_lock( &m->statsLock );
	lastVblank = m->lastVblank;
	os_unfair_lock_unlock( &m->statsLock );

	bool sync = ( interval > 0 || m->presentMode == MTL_PRESENT_MAILBOX );
	bool aimed = ( interval == 0 && m->presentMode == MTL_PRESENT_MAILBOX &&
	               lastVblank > 0.0 && m->fixedLead <= 0.0 );
	double target = m->targetVblank;
	double refresh = m->refresh;
	double asked;
	id<CAMetalDrawable> drawable;
	id<MTLCommandBuffer> cb;
	id<MTLBlitCommandEncoder> blit;
	id<MTLTexture> source = ( slot < MTL_FRAME_SLOTS ) ? m->slotPresentTex[slot] : nil;
	uintptr_t texId;

	if ( !m->layer || !source ) {
		return;
	}

	if ( m->displaySync != (int)sync ) {
		m->layer.displaySyncEnabled = sync ? YES : NO;
		m->displaySync = (int)sync;
	}

	asked = CACurrentMediaTime();
	drawable = [m->layer nextDrawable];
	mtl_trace_line( "W %.6f %.3f\n", now, ( CACurrentMediaTime() - asked ) * 1000.0 );
	if ( !drawable ) {
		return;
	}
	if ( drawable.texture.width != source.width || drawable.texture.height != source.height ) {
		return;
	}

	cb = [m->queue commandBuffer];
	if ( !cb ) {
		return;
	}
	cb.label = @"qlm.present.sync";

	blit = [cb blitCommandEncoder];
	if ( !blit ) {
		return;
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

	texId = (uintptr_t)(__bridge void *)drawable.texture;
	__weak MtlRuntime *weakM = m;
	[cb addCompletedHandler:^( id<MTLCommandBuffer> completed ) {
		MtlRuntime *live = weakM;
		double gpu = completed.GPUEndTime - completed.GPUStartTime;
		if ( live && gpu > 0.0 ) {
			mtl_present_record_present_gpu_time( live, gpu );
		}
	}];
	[drawable addPresentedHandler:^( id<MTLDrawable> flipped ) {
		MtlRuntime *live = weakM;
		if ( !live ) {
			return;
		}
		os_unfair_lock_lock( &live->statsLock );
		if ( live->inFlight > 0 ) {
			live->inFlight--;
		}
		if ( flipped.presentedTime > 0.0 ) {
			live->lastVblank = flipped.presentedTime;
			mtl_count_flip_locked( live, sync ? 's' : 't', now, flipped.presentedTime, 0.0, texId, 0.0 );
			if ( aimed ) {
				double margin = live->margin > 0.0 ? live->margin : MTL_MARGIN_START;
				if ( flipped.presentedTime - target > refresh * 0.5 ) {
					live->late++;
					margin += 0.0005;
				} else {
					margin -= 0.00001;
				}
				live->margin = margin < MTL_MARGIN_MIN ? MTL_MARGIN_MIN
				             : margin > MTL_MARGIN_MAX ? MTL_MARGIN_MAX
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
}

void mtl_present_init( MtlRuntime *m ) {
	const char *oneEnv = getenv( "QLM_ONE_ON_ITS_WAY" );
	const char *statsEnv = getenv( "QLM_STATS" );

	m->presentMode = mtl_parse_present_mode();
	m->fixedLead = mtl_parse_fixed_lead();
	m->oneOnItsWay = ( oneEnv && *oneEnv ) ? ( oneEnv[0] != '0' ) : YES;
	m->displayID = kCGNullDirectDisplay;
	m->lastDisplayCheck = 0.0;
	m->statsInterval = ( statsEnv && *statsEnv && atoi( statsEnv ) > 0 ) ? (uint64_t)atoi( statsEnv ) : 0;
	m->statsFrames = 0;
	m->statsWindowStart = CACurrentMediaTime();

	if ( !m->offscreen && m->layer ) {
		mtl_present_sync_display( m );
		m->lastDisplayCheck = m->statsWindowStart;
	} else {
		os_unfair_lock_lock( &m->statsLock );
		m->refresh = mtl_display_refresh( CGMainDisplayID() );
		os_unfair_lock_unlock( &m->statsLock );
	}
}

void mtl_present_shutdown( MtlRuntime *m ) {
	if ( !m ) {
		return;
	}

	pthread_mutex_lock( &m->onWayLock );
	m->onWayStop = YES;
	m->onWayIdle = YES;
	pthread_cond_broadcast( &m->onWayCond );
	pthread_mutex_unlock( &m->onWayLock );

	pthread_mutex_lock( &m->asyncLock );
	BOOL started = m->asyncStarted;
	pthread_t tid = m->asyncThread;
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

	mtl_display_clock_stop();
}

void vk_present_frame( void ) {
	MtlRuntime *m = g_mtl;

	if ( !m ) {
		GLimp_EndFrame();
		return;
	}

	@autoreleasepool {
		double now = CACurrentMediaTime();
		int interval = r_swapInterval ? r_swapInterval->integer : 0;
		uint32_t slot = m->lastSubmittedSlot;
		double swapTime = ( ( m->offscreen || !m->layer ) && m->slotSubmitTime[slot] > 0.0 )
			? m->slotSubmitTime[slot]
			: now;

		if ( interval < 0 ) {
			interval = 0;
		}

		mtl_trace_line( "S %.6f %d %d\n", swapTime, interval, (int)m->presentMode );

		if ( m->lastSwap > 0.0 ) {
			double dt = now - m->lastSwap;
			if ( dt > 0.0 && dt < 0.1 ) {
				m->frameTime = ( m->frameTime > 0.0 ) ? ( m->frameTime * 0.9 + dt * 0.1 ) : dt;
			}
			if ( dt > 0.0 && dt < 1.0 ) {
				os_unfair_lock_lock( &m->statsLock );
				if ( m->frameSampleCount < MTL_FLIP_SAMPLES ) {
					m->frameSamples[m->frameSampleCount++] = (float)( dt * 1000.0 );
				}
				os_unfair_lock_unlock( &m->statsLock );
			}
		}
		m->lastSwap = now;

		if ( !m->offscreen && m->layer ) {
			if ( now - m->lastDisplayCheck >= 1.0 ) {
				m->lastDisplayCheck = now;
				mtl_present_sync_display( m );
			}
			BOOL useAsync = ( interval == 0 && m->presentMode == MTL_PRESENT_ASYNC ) ? YES : NO;

			if ( useAsync ) {
				BOOL asyncOk = YES;
				pthread_mutex_lock( &m->onWayLock );
				m->onWayIdle = NO;
				pthread_mutex_unlock( &m->onWayLock );

				pthread_mutex_lock( &m->asyncLock );
				m->asyncPresentTex = ( slot < MTL_FRAME_SLOTS ) ? m->slotPresentTex[slot] : nil;
				m->asyncSwapTime = now;
				m->asyncSeq++;
				m->asyncIdle = NO;
				if ( !m->asyncStarted ) {
					if ( pthread_create( &m->asyncThread, NULL, mtl_async_presenter_main, (__bridge void *)m ) == 0 ) {
						m->asyncStarted = YES;
					} else {
						ri.Printf( PRINT_WARNING, "renderermtl: failed to spawn async presenter thread; falling back to tear mode\n" );
						m->presentMode = MTL_PRESENT_TEAR;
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
				mtl_present_async_pause( m );
				if ( mtl_frame_is_shown( m, interval, now ) ) {
					mtl_present_direct( m, slot, interval, now );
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
		mtl_present_log_stats_if_due( m, NO );

		vk.cmd = &m->tess[m->frameSlot];
		GLimp_EndFrame();
	}
}
