import os
from pathlib import Path
import subprocess
import sys
import tempfile

src = Path(sys.argv[1]) / "src"
demo = (src / "framework/async/MultiViewDemo.cpp").read_text()
network = (src / "game/Game_network.cpp").read_text()
player = (src / "game/Player.cpp").read_text()


def section(source, start, end):
    return source.split(start, 1)[1].split(end, 1)[0]


def block(source, start, end):
    return source[source.index(start):source.index(end, source.index(start))]


def body(source, signature):
    return section(source, signature + " {", "\n}")


fixture = r"""
#include <cassert>
#include <cstring>
#include <algorithm>
constexpr auto Max = [](int a, int b) { return std::max(a, b); };
constexpr int MAX_USERCMD_BACKUP = 8, MAX_ASYNC_CLIENTS = 2;
struct { int GetUserCmdMSec() { return 16; } } clockSource, *common = &clockSource;
struct gameReturn_t { int sessionCommand; };
namespace idAsyncNetwork {
    void DuplicateUsercmd(int, int, int, int) {}
    void ExecuteSessionCommand(int) {}
}
struct CVar {
    bool value = false;
    bool GetBool() const { return value; }
    void SetBool(bool b) { value = b; }
    CVar *Find(const char *name) { assert(!strcmp(name, "mvd_seekPresentation")); return this; }
} mvd_seeking, mvd_seekPresentation, *cvarSystem = &mvd_seekPresentation, mvd_paused;
using idCVar = CVar;
enum { DEMO_PLAYING, DEMO_NONE, MVD_PLAYING, MAX_WEAPONS = 16,
       ANIMCHANNEL_TORSO, ANIMCHANNEL_LEGS };
struct Weapon {
    enum Pose { Ready, Lowering, Holstered, Raising } pose = Raising;
    int catches = 0;
    void NetCatchup() { pose = Ready; ++catches; }
    void SetNetRaiseStartTime(int) { pose = Raising; }
    bool IsReady() { return pose == Ready; }
    bool IsReloading() { return false; }
    bool IsHolstered() { return pose == Holstered; }
    bool AmmoAvailable() { return true; }
    void PutAway() { pose = Lowering; }
    void Raise() { pose = Raising; }
};
struct idPlayer {
    int health = 100, currentWeapon = 1, idealWeapon = 1, netWeaponRaiseTime = -1;
    bool spectating = false, weaponViewModel = true, weaponWorldModel = true;
    bool weaponCatchup = false, weaponGone = false;
    Weapon storage, *weapon = &storage;
    void SetWeapon(int slot) {
        if (weapon && slot == currentWeapon) return;
        currentWeapon = slot;
        weapon = slot < 0 ? nullptr : &storage;
        storage.pose = Weapon::Raising;
    }
    void SetAnimState(int, const char*, int) {}
    void UpdateState() {}
    void NextBestWeapon() { assert(false); }
    void ResetWeaponForDemoSeek() { @RESET@ }
    void UpdateWeapon();
};
struct Game {
    bool isMultiplayer = true, isClient = true;
    int demoState = DEMO_PLAYING, numClients = 2;
    idPlayer players[2];
    idPlayer *GetClientByNum(int slot) { return &players[slot]; }
    void UpdateAdvertisedRemoteExtrapolation() {}
    struct { void ClientRun() {} } mpGame;
    void ClientRun() { @RUN@ }
    gameReturn_t ClientPrediction(int, int*, bool) {
        for (auto &p : players)
            if (!p.spectating) p.UpdateWeapon();
        return {};
    }
};
Game *game;
#define gameLocal (*game)
void idPlayer::UpdateWeapon() {
    @INIT@
    @COMBAT@
}
struct Playback {
    int state = MVD_PLAYING;
    bool seekInProgress = false, forcePresentationFrame = false, haveSnapshot = true;
    int latestSnapshotClientFrame = 0, predictionGameFrame = 0, viewClient = 0;
    int playbackGameTime = 154100, latestSnapshotStampTime = 154100;
    int playbackUsercmds[MAX_USERCMD_BACKUP][MAX_ASYNC_CLIENTS] = {};
    void RunClientPrediction() { @PREDICT@ }
    bool budgetExhausted = false;
    int seekTargetGameTime = 0;
    bool ResetPlaybackStream() {
        for (auto &p : game->players) p.SetWeapon(-1);
        return true;
    }
    struct idStr { const char *c_str() const { return ""; } } lastError;
    void FinishPlayback(const char*, bool) { assert(false); }
    bool seek(int target) {
        @TARGET@
        @REWIND@
        return true;
    }
    void ProcessSeekBudget() {
        if (budgetExhausted) return;
        for (auto &p : game->players) p.idealWeapon = 1;
        playbackGameTime = latestSnapshotStampTime = seekTargetGameTime;
        seekInProgress = false;
        mvd_seeking.SetBool(false);
    }
    struct { void GetDirectUsercmd() {} } input, *usercmdGen = &input;
    void frame() {
        @SEEK@
        @PRESENT@
        RunClientPrediction();
        forcePresentationFrame = false;
    }
};
int main() {
    for (bool multiplayer : {false, true}) {
        Game match;
        game = &match;
        game->demoState = DEMO_NONE;
        game->isMultiplayer = game->isClient = multiplayer;
        auto &p = game->players[0];
        p.storage.pose = Weapon::Ready;
        p.idealWeapon = 2;
        mvd_seekPresentation.SetBool(true);
        game->ClientRun();
        mvd_seekPresentation.SetBool(false);
        p.UpdateWeapon();
        assert(p.weapon->pose == Weapon::Lowering);
        p.storage.pose = Weapon::Holstered;
        p.UpdateWeapon();
        assert(p.currentWeapon == 2 && p.weapon->pose == Weapon::Raising && !p.storage.catches);
    }
    for (bool paused : {true, false}) {
        for (int previous : {1, 2, 3}) {
            for (auto pose : {Weapon::Lowering, Weapon::Raising, Weapon::Holstered, Weapon::Ready}) {
                Game match;
                game = &match;
                Playback demo;
                mvd_paused.SetBool(paused);
                for (auto &p : game->players) {
                    p.idealWeapon = previous;
                    p.SetWeapon(previous);
                    p.storage.pose = pose;
                    p.netWeaponRaiseTime = 500;
                }
                demo.playbackGameTime = previous == 3 ? 180000 : 130000;
                assert(demo.seek(154100));
                demo.budgetExhausted = true;
                demo.frame();
                assert(!game->players[0].storage.catches);
                demo.budgetExhausted = false;
                demo.frame();
                for (auto &p : game->players) {
                    assert(p.currentWeapon == 1 && p.weapon && p.weapon->IsReady());
                    assert(p.storage.catches == 1 && p.netWeaponRaiseTime == -1);
                }
                assert(!mvd_seekPresentation.GetBool());
                for (auto &p : game->players) p.idealWeapon = 2;
                demo.forcePresentationFrame = paused;
                mvd_paused.SetBool(false);
                demo.playbackGameTime += 32;
                demo.frame();
                for (auto &p : game->players) {
                    assert(p.currentWeapon == 1 && p.weapon->pose == Weapon::Lowering);
                    p.weapon->pose = Weapon::Holstered;
                }
                demo.playbackGameTime += 16;
                demo.frame();
                for (auto &p : game->players)
                    assert(p.currentWeapon == 2 && p.weapon->pose == Weapon::Raising && p.storage.catches == 1);
            }
        }
    }
}
"""
frame = body(demo, "void idMultiViewDemo::RunPlaybackFrame()")
seek = body(demo, "bool idMultiViewDemo::SeekToMS( int relativeTimeMS )")
parts = {
    "TARGET": block(seek, "seekTargetGameTime = target", "// A keyframe"),
    "REWIND": block(seek, "if ( !positioned && backward )", "if ( sessLocal.sw"),
    "RESET": body(player, "void idPlayer::ResetWeaponForDemoSeek( void )") if "idPlayer::ResetWeaponForDemoSeek" in player else "",
    "RUN": body(network, "void idGameLocal::ClientRun( void )"),
    "INIT": section(player, "void idPlayer::UpdateWeapon( void ) {", "if ( hiddenWeapon && tipUp"),
    "COMBAT": block(body(player, "void idPlayer::Weapon_Combat( void )"), "if ( idealWeapon", "// check for attack"),
    "PREDICT": body(demo, "void idMultiViewDemo::RunClientPrediction()"),
    "SEEK": section(frame, "preferredFollowClient = currentFollowClient;\n\t\t}\n\t}", "const int now ="),
    "PRESENT": block(frame, "if ( mvd_paused.GetBool() && !forcePresentationFrame )", "if ( clientView )"),
}
for key, value in parts.items():
    fixture = fixture.replace(f"@{key}@", value)
with tempfile.TemporaryDirectory() as tmp:
    exe = Path(tmp) / "seek"
    subprocess.run([os.environ.get("CXX", "c++"), "-std=c++17", "-x", "c++", "-", "-o", exe],
                   input=fixture, text=True, check=True)
    subprocess.run([exe], cwd=tmp, check=True)
print("MVD weapon seek and continuous switches passed")
