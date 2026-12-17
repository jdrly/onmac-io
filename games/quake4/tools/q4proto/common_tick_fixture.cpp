#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>

#define ID_INLINE inline
#define USERCMD_HZ 60
#define USERCMD_MSEC 16

namespace idMath {
inline int ClampInt( int min, int max, int value ) {
	return value < min ? min : ( value > max ? max : value );
}
}

template<typename T>
inline T Max( T a, T b ) {
	return a > b ? a : b;
}

static int com_ticNumber = 0;
static int g_csDepth = 0;

static void Sys_EnterCriticalSection() {
	g_csDepth++;
}

static void Sys_LeaveCriticalSection() {
	g_csDepth--;
}

struct StubCommon {
	void Printf( const char *, ... ) {}
};

static StubCommon g_stubCommon;
static StubCommon *common = &g_stubCommon;

static const int ASYNC_CLIENT_MAX_NETWORK_TIME = 2147483647 - 65536;

@PRODUCTION_COMMON_TICK@
@PRODUCTION_VALID_NETWORK_TIMING@

static void require( bool cond, const char *msg ) {
	if ( !cond ) {
		std::fprintf( stderr, "FAIL: %s\n", msg );
		std::exit( 1 );
	}
}

int main() {
	require( Common_UserCmdMsecForSiFps( 0 ) == 16, "si_fps=0 msec" );
	require( Common_UserCmdMsecForSiFps( 10 ) == 33, "si_fps=10 clamped msec" );
	require( Common_UserCmdMsecForSiFps( 30 ) == 33, "si_fps=30 msec" );
	require( Common_UserCmdMsecForSiFps( 60 ) == 16, "si_fps=60 msec" );
	require( Common_UserCmdMsecForSiFps( 90 ) == 11, "si_fps=90 msec" );
	require( Common_UserCmdMsecForSiFps( 120 ) == 8, "si_fps=120 msec" );
	require( Common_UserCmdMsecForSiFps( 240 ) == 4, "si_fps=240 msec" );
	require( Common_UserCmdMsecForSiFps( 250 ) == 4, "si_fps=250 msec" );
	require( Common_UserCmdMsecForSiFps( 500 ) == 4, "si_fps=500 clamped msec" );

	for ( int fps = 30; fps <= 250; ++fps ) {
		for ( int r = 0; r < 2; ++r ) {
			const bool retail = ( r != 0 );
			Common_SetUserCmdRate( fps, retail );
			const int hz = openQ4_userCmdHz.load();
			const int msec = openQ4_userCmdMsec.load();
			const bool exact60 = openQ4_userCmdExact60Hz.load();
			require( msec >= 4 && msec <= 33, "msec range" );
			require( hz >= 30 && hz <= 250, "hz range" );
			require( exact60 == ( !retail && fps == 60 ), "exact60 mode" );
		}
	}

	Common_ResetUserCmdRate();
	require( openQ4_userCmdHz.load() == 60, "reset hz" );
	require( openQ4_userCmdMsec.load() == 16, "reset msec" );
	require( openQ4_userCmdExact60Hz.load() == true, "reset exact60" );

	Common_SetUserCmdRate( 60, true );
	require( openQ4_userCmdHz.load() == 62 && openQ4_userCmdMsec.load() == 16 && !openQ4_userCmdExact60Hz.load(), "retail 60" );

	Common_SetUserCmdRate( 90, true );
	require( openQ4_userCmdHz.load() == 90 && openQ4_userCmdMsec.load() == 11 && !openQ4_userCmdExact60Hz.load(), "retail 90" );

	Common_SetUserCmdRate( 240, true );
	require( openQ4_userCmdHz.load() == 250 && openQ4_userCmdMsec.load() == 4 && !openQ4_userCmdExact60Hz.load(), "retail 240" );

	com_ticNumber = 0;
	openQ4_ticEpochTic = 0;
	openQ4_ticEpochMs = 0;
	Common_ResetUserCmdRate();

	struct Step {
		int siFps;
		bool retail;
		int tics;
	};
	const Step schedule[] = {
		{ 60, false, 120 },
		{ 90, true, 90 },
		{ 240, true, 250 },
		{ 60, false, 60 },
		{ 30, false, 30 },
		{ 240, false, 500 },
		{ 60, false, 120 },
	};

	int lastMs = Common_GetMonotonicTicTime( com_ticNumber );
	for ( const Step &st : schedule ) {
		Common_SetUserCmdRate( st.siFps, st.retail );
		const int startMs = Common_GetMonotonicTicTime( com_ticNumber );
		require( startMs == lastMs, "zero discontinuity on rate switch" );
		for ( int i = 0; i < st.tics; ++i ) {
			com_ticNumber++;
			const int nowMs = Common_GetMonotonicTicTime( com_ticNumber );
			require( nowMs > lastMs, "monotonic advance" );
			lastMs = nowMs;
		}
		const int expectedSpan = openQ4_userCmdExact60Hz.load()
			? ( st.tics * 1000 ) / 60
			: st.tics * openQ4_userCmdMsec.load();
		require( lastMs - startMs == expectedSpan, "segment span exact" );
	}
	require( g_csDepth == 0, "critical section balanced" );

	const int exact60MaxFrame = 128845085;
	const int exact60MaxTime = static_cast<int>( ( static_cast<long long>( exact60MaxFrame ) * 1000 ) / 60 );
	require( AsyncClient_ValidNetworkTimingForRate( exact60MaxFrame, exact60MaxTime, 60, false ), "exact60 max frame accepted" );
	require( !AsyncClient_ValidNetworkTimingForRate( exact60MaxFrame + 1, exact60MaxTime, 60, false ), "exact60 max+1 rejected" );
	require( !AsyncClient_ValidNetworkTimingForRate( 134000000, 2144000000, 60, false ), "exact60 134M rejected" );
	require( !AsyncClient_ValidNetworkTimingForRate( exact60MaxFrame + 1, exact60MaxTime, 0, false ), "si_fps=0 uses exact60 bound" );

	require( AsyncClient_ValidNetworkTimingForRate( 1000, 16000, 60, true ), "retail 60 valid" );
	require( AsyncClient_ValidNetworkTimingForRate( 1000, 11000, 90, false ), "90hz 11ms valid" );
	require( !AsyncClient_ValidNetworkTimingForRate( 1000, 16000, 90, false ), "90hz rejects 16ms time" );
	require( AsyncClient_ValidNetworkTimingForRate( 1000, 4000, 240, false ), "240hz 4ms valid" );
	require( !AsyncClient_ValidNetworkTimingForRate( 1000, 16000, 240, false ), "240hz rejects 16ms time" );
	require( !AsyncClient_ValidNetworkTimingForRate( -1, 0, 240, false ), "negative frame rejected" );
	require( !AsyncClient_ValidNetworkTimingForRate( 0, -1, 240, false ), "negative time rejected" );
	require( !AsyncClient_ValidNetworkTimingForRate( 1000, ASYNC_CLIENT_MAX_NETWORK_TIME + 1, 240, false ), "max time+1 rejected" );

	std::printf( "ok common-tick-and-bounds\n" );
	return 0;
}
