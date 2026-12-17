#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <deque>
#include <vector>

#define ID_INLINE inline

namespace idMath {
inline int ClampInt( int min, int max, int value ) {
	return value < min ? min : ( value > max ? max : value );
}
}

static const int PREDICTION_FAST_ADJUST = 4;
static const int MAX_USERCMD_PACKET_COMMANDS = 11;
static const int MAX_PREDICTION_MSEC = 1000;
static const int FRAME_CLAMP_MSEC = 100;
static const int USERCMD_BACKUP = 5;

@PRODUCTION_PREDICTION_MARGIN@

struct TickMode {
	const char *name;
	int siFps;
	int hz;
	int msec;
	bool exact60;

	int DeltaMsec( int gameFrame ) const {
		if ( !exact60 ) {
			return msec;
		}
		const int tic = gameFrame + 1;
		return ( tic * 1000 ) / 60 - ( ( tic - 1 ) * 1000 ) / 60;
	}
};

static TickMode g_mode = { "60hz", 60, 60, 16, true };

static int AsyncClient_MaxPredictionMsec() {
	return MAX_PREDICTION_MSEC;
}

static int AsyncClient_NextGameFrameMsec( int gameFrame ) {
	return g_mode.DeltaMsec( gameFrame );
}

static int AsyncClient_ConfiguredPredictionMsec( int gameFrame ) {
	return std::min( AsyncClient_NextGameFrameMsec( gameFrame ), AsyncClient_MaxPredictionMsec() );
}

@PRODUCTION_PREDICTION_COVER@
@PRODUCTION_USERCMDS_PER_PACKET@

struct ClientState {
	int gameFrame = 0;
	int gameTime = 0;
	int gameTimeResidual = 0;
	int clientPredictTime = 0;
	int clientPrediction = 0;
	int snapshotGameFrame = 0;
	int snapshotGameTime = 0;
	int clientTime = 0;
	idPredictionMargin predictionMargin;
};

struct SnapshotPkt {
	int deliverAtMs;
	int frame;
	int time;
	int aheadOfServer;
};

struct UsercmdPkt {
	int deliverAtMs;
	int latestFrame;
	int count;
};

static bool ApplySnapshotTiming( ClientState &client, int aheadOfServer ) {
	int &gameFrame = client.gameFrame;
	int &gameTime = client.gameTime;
	int &gameTimeResidual = client.gameTimeResidual;
	int &clientPredictTime = client.clientPredictTime;
	int &clientPrediction = client.clientPrediction;
	int &snapshotGameTime = client.snapshotGameTime;
	idPredictionMargin &predictionMargin = client.predictionMargin;
	const int snapshotGameFrame = client.snapshotGameFrame;
	int delta = 0;
	(void)snapshotGameFrame;
	(void)delta;

@PRODUCTION_SNAPSHOT_TIMING@

	return predictionResynced;
}

struct SimResult {
	int settledResyncs = 0;
	int settledLateFrames = 0;
	int settledServerFrames = 0;
	int maxPrediction = 0;
	int minAhead = 1000000;
	int maxAhead = -1000000;
	int maxAbsError = 0;
};

static SimResult RunClosedLoop(
	const TickMode &mode,
	int oneWayDelayMs,
	int renderFrameMs,
	int jitterMs,
	bool injectHitches,
	int durationMs )
{
	g_mode = mode;
	ClientState client;
	client.clientPrediction = std::min( MAX_PREDICTION_MSEC, oneWayDelayMs * 2 + mode.msec );
	client.clientPredictTime = client.clientPrediction;

	int serverFrame = 0;
	int serverTime = 0;
	int serverResidual = 0;
	int serverSnapshotAccum = 0;
	int latestServerCmdFrame = -1;
	int nextRenderAt = renderFrameMs;
	int nextHitchAt = 2500;
	std::uint32_t rng = 0x13579BDFu ^ static_cast<std::uint32_t>( mode.siFps * 97 + oneWayDelayMs * 13 + renderFrameMs );
	auto nextRand = [&]() -> std::uint32_t {
		rng = rng * 1664525u + 1013904223u;
		return rng;
	};

	std::deque<SnapshotPkt> toClient;
	std::deque<UsercmdPkt> toServer;
	SimResult out;
	const int settleMs = 4000;

	for ( int now = 1; now <= durationMs; ++now ) {
		serverResidual += 1;
		while ( !toServer.empty() && toServer.front().deliverAtMs <= now ) {
			const UsercmdPkt pkt = toServer.front();
			toServer.pop_front();
			if ( pkt.latestFrame > latestServerCmdFrame ) {
				latestServerCmdFrame = pkt.latestFrame;
			}
		}

		while ( serverResidual >= mode.DeltaMsec( serverFrame ) ) {
			const int step = mode.DeltaMsec( serverFrame );
			if ( now >= settleMs ) {
				out.settledServerFrames++;
				if ( latestServerCmdFrame < serverFrame ) {
					out.settledLateFrames++;
				}
			}
			serverFrame++;
			serverTime = serverFrame * mode.msec;
			serverResidual -= step;
			serverSnapshotAccum += step;
		}

		if ( serverSnapshotAccum >= 33 ) {
			serverSnapshotAccum = 0;
			const int clientAhead = ( latestServerCmdFrame >= 0 ? latestServerCmdFrame * mode.msec : 0 ) - serverTime - serverResidual;
			const int j = jitterMs > 0 ? static_cast<int>( nextRand() % static_cast<std::uint32_t>( jitterMs + 1 ) ) : 0;
			toClient.push_back( SnapshotPkt{ now + oneWayDelayMs + j, serverFrame, serverTime, clientAhead } );
		}

		if ( now < nextRenderAt ) {
			continue;
		}
		int frameElapsed = renderFrameMs;
		if ( injectHitches && now >= nextHitchAt && now <= 6000 ) {
			frameElapsed = 120;
			nextHitchAt = now + 900;
		}
		nextRenderAt = now + frameElapsed;

		const int clampedMsec = std::min( FRAME_CLAMP_MSEC, frameElapsed );
		client.clientTime += clampedMsec;
		client.predictionMargin.Frame( client.clientTime, clampedMsec, FRAME_CLAMP_MSEC,
			AsyncClient_PredictionCoverMsec( client.gameFrame ) );
		client.gameTimeResidual += clampedMsec;

		while ( !toClient.empty() && toClient.front().deliverAtMs <= now ) {
			const SnapshotPkt snap = toClient.front();
			toClient.pop_front();
			client.snapshotGameFrame = snap.frame;
			client.snapshotGameTime = snap.time;
			const bool resynced = ApplySnapshotTiming( client, snap.aheadOfServer );
			if ( now >= settleMs ) {
				if ( resynced ) {
					out.settledResyncs++;
				}
				out.maxPrediction = std::max( out.maxPrediction, client.clientPrediction );
				out.minAhead = std::min( out.minAhead, snap.aheadOfServer );
				out.maxAhead = std::max( out.maxAhead, snap.aheadOfServer );
				const int err = std::abs( client.gameTime - ( snap.time + client.clientPrediction ) );
				out.maxAbsError = std::max( out.maxAbsError, err );
			}
		}

		int sentThisFrame = 0;
		while ( client.gameTimeResidual + client.clientPredictTime >= AsyncClient_NextGameFrameMsec( client.gameFrame ) ) {
			const int nextMsec = AsyncClient_NextGameFrameMsec( client.gameFrame );
			const int numCmds = AsyncClient_UsercmdsPerPacket( USERCMD_BACKUP, sentThisFrame );
			sentThisFrame++;
			const int j = jitterMs > 0 ? static_cast<int>( nextRand() % static_cast<std::uint32_t>( jitterMs + 1 ) ) : 0;
			toServer.push_back( UsercmdPkt{ now + oneWayDelayMs + j, client.gameFrame, numCmds } );
			client.gameFrame++;
			client.gameTime = client.gameFrame * mode.msec;
			client.gameTimeResidual -= nextMsec;
		}
	}
	return out;
}

int main() {
	const TickMode modes[] = {
		{ "60hz-openq4", 60, 60, 16, true },
		{ "90hz-11ms",   90, 90, 11, false },
		{ "240hz-4ms",  240, 250, 4, false },
	};
	const int delays[] = { 0, 25, 60 };
	const int renderRates[] = { 4, 16, 33 };

	for ( const TickMode &mode : modes ) {
		for ( int delay : delays ) {
			for ( int renderMs : renderRates ) {
				const SimResult res = RunClosedLoop( mode, delay, renderMs, 2, false, 12000 );
				if ( res.settledServerFrames <= 0 ) {
					std::fprintf( stderr, "FAIL %s delay=%d render=%d: no server frames\n", mode.name, delay, renderMs );
					return 1;
				}
				if ( res.settledResyncs != 0 ) {
					std::fprintf( stderr, "FAIL %s delay=%d render=%d: resyncs=%d\n",
						mode.name, delay, renderMs, res.settledResyncs );
					return 1;
				}
				const double lateRatio = static_cast<double>( res.settledLateFrames ) / res.settledServerFrames;
				if ( lateRatio > 0.02 ) {
					std::fprintf( stderr, "FAIL %s delay=%d render=%d: lateRatio=%.4f (%d/%d)\n",
						mode.name, delay, renderMs, lateRatio, res.settledLateFrames, res.settledServerFrames );
					return 1;
				}
				if ( res.maxPrediction > MAX_PREDICTION_MSEC || res.maxAbsError > 120 ) {
					std::fprintf( stderr, "FAIL %s delay=%d render=%d: maxPred=%d maxErr=%d\n",
						mode.name, delay, renderMs, res.maxPrediction, res.maxAbsError );
					return 1;
				}
			}
		}
		const SimResult hitch = RunClosedLoop( mode, 25, 16, 2, true, 14000 );
		if ( hitch.settledResyncs > 3 || hitch.maxPrediction > 400 ) {
			std::fprintf( stderr, "FAIL %s hitch: resyncs=%d maxPred=%d\n",
				mode.name, hitch.settledResyncs, hitch.maxPrediction );
			return 1;
		}
		std::printf( "ok %s: settled predictions bounded, hitch recovery ok (maxPred=%d)\n",
			mode.name, hitch.maxPrediction );
	}
	return 0;
}
