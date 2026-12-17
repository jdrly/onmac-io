#include <cmath>
#include <cstdio>
#include <cstdlib>

#define USERCMD_HZ 60
#define USERCMD_MSEC 16
#define WATERLEVEL_HEAD 3

template<typename T>
inline T Max( T a, T b ) {
	return a > b ? a : b;
}

struct StubCVar {
	int val;
	int GetInteger() const { return val; }
	bool GetBool() const { return val != 0; }
};

struct StubCommon {
	int hz = 60;
	int msec = 16;
	int GetUserCmdHz() const { return hz; }
	int GetUserCmdMSec() const { return msec; }
};

struct StubGameLocal {
	int framenum = 0;
	int mHz = 60;
	int GetMHz() const { return mHz; }
	void Printf( const char *, ... ) {}
};

struct StubPhysics {
	int waterLevel = 0;
	int GetWaterLevel() const { return waterLevel; }
};

static StubCommon g_common;
static StubCommon *common = &g_common;
static StubGameLocal gameLocal;
static StubCVar pm_airTics{ 1800 };
static StubCVar pm_waterAirTics{ 720 };

static void RunAirStep( bool inWater, int &airTics, int &outSteps, int &outDrain ) {
	StubPhysics physicsObj{ inWater ? WATERLEVEL_HEAD : 0 };
	const bool noclip = false;
	const bool spectating = false;
	bool newAirless = false;
	(void)newAirless;

@PRODUCTION_UPDATE_AIR_DRAIN@

	outSteps = airSteps;
	outDrain = airDrain;
	airTics -= airDrain;
}

struct RateCase {
	const char *name;
	int cmdHz;
	int cmdMsec;
	int gameMHz;
	bool exact60;
	double expectedDrownSec;
	double expectedVacuumSec;
	double expectedRegainSec;
	double tolSec;
};

static double FrameToSec( int frames, int cmdMsec, bool exact60 ) {
	if ( exact60 ) {
		return static_cast<double>( ( static_cast<long long>( frames ) * 1000 ) / 60 ) / 1000.0;
	}
	return static_cast<double>( frames * cmdMsec ) / 1000.0;
}

int main() {
	const RateCase cases[] = {
		{ "60hz-openq4",      60, 16, 60, true,  12.0, 30.0, 15.0, 0.05 },
		{ "60hz-sp-slowtime", 60, 16, 30, true,  12.0, 30.0, 15.0, 0.05 },
		{ "60hz-retail",      62, 16, 62, false, 12.0, 30.0, 15.0, 0.08 },
		{ "90hz-11ms",        90, 11, 90, false, 12.0, 30.0, 15.0, 0.08 },
		{ "240hz-4ms",       250,  4, 250, false, 12.0, 30.0, 15.0, 0.05 },
		{ "30hz-33ms",        30, 33, 30, false, 12.0, 30.0, 15.0, 0.10 },
	};

	int base60DrownFrames = 0;
	int base60VacuumFrames = 0;

	for ( const RateCase &rc : cases ) {
		g_common.hz = rc.cmdHz;
		g_common.msec = rc.cmdMsec;
		gameLocal.mHz = rc.gameMHz;

		int air = 1800;
		int drownFrames = 0;
		for ( int f = 1; f <= rc.cmdHz * 60 && air > 0; ++f ) {
			gameLocal.framenum = f;
			int steps = 0;
			int drain = 0;
			RunAirStep( true, air, steps, drain );
			drownFrames = f;
		}
		const double drownSec = FrameToSec( drownFrames, rc.cmdMsec, rc.exact60 );

		air = 1800;
		int vacuumFrames = 0;
		for ( int f = 1; f <= rc.cmdHz * 60 && air > 0; ++f ) {
			gameLocal.framenum = f;
			int steps = 0;
			int drain = 0;
			RunAirStep( false, air, steps, drain );
			vacuumFrames = f;
		}
		const double vacuumSec = FrameToSec( vacuumFrames, rc.cmdMsec, rc.exact60 );

		air = 0;
		int regainFrames = 0;
		for ( int f = 1; f <= rc.cmdHz * 60 && air < 1800; ++f ) {
			gameLocal.framenum = f;
			int steps = 0;
			int drain = 0;
			int scratch = 1800;
			RunAirStep( false, scratch, steps, drain );
			air += 2 * steps;
			regainFrames = f;
		}
		const double regainSec = FrameToSec( regainFrames, rc.cmdMsec, rc.exact60 );

		if ( rc.cmdHz == 60 && rc.gameMHz == 60 ) {
			base60DrownFrames = drownFrames;
			base60VacuumFrames = vacuumFrames;
			if ( drownFrames != 720 || vacuumFrames != 1800 ) {
				std::fprintf( stderr, "FAIL %s: expected 720/1800 frames, got %d/%d\n",
					rc.name, drownFrames, vacuumFrames );
				return 1;
			}
		}
		if ( rc.cmdHz == 60 && rc.gameMHz == 30 ) {
			if ( drownFrames != base60DrownFrames || vacuumFrames != base60VacuumFrames ) {
				std::fprintf( stderr, "FAIL %s: SP slowtime changed per-frame air (%d/%d vs %d/%d)\n",
					rc.name, drownFrames, vacuumFrames, base60DrownFrames, base60VacuumFrames );
				return 1;
			}
		}

		if ( std::fabs( drownSec - rc.expectedDrownSec ) > rc.tolSec ||
			 std::fabs( vacuumSec - rc.expectedVacuumSec ) > rc.tolSec ||
			 std::fabs( regainSec - rc.expectedRegainSec ) > rc.tolSec ) {
			std::fprintf( stderr, "FAIL %s: drown=%.3fs vacuum=%.3fs regain=%.3fs\n",
				rc.name, drownSec, vacuumSec, regainSec );
			return 1;
		}
		std::printf( "ok %s: drown=%.3fs (%df) vacuum=%.3fs (%df) regain=%.3fs (%df)\n",
			rc.name, drownSec, drownFrames, vacuumSec, vacuumFrames, regainSec, regainFrames );
	}
	return 0;
}
