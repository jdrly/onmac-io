#include <cmath>
#include <cstdio>
#include <cstdlib>

struct idVec3 {
    float x, y, z;
    idVec3() : x(0), y(0), z(0) {}
    idVec3(float a, float b, float c) : x(a), y(b), z(c) {}
    idVec3 operator-(const idVec3 &o) const { return {x - o.x, y - o.y, z - o.z}; }
    float LengthSqr() const { return *this * *this; }
    void Lerp(const idVec3 &a, const idVec3 &b, float t) { *this = a + (b - a) * t; }
    idVec3 operator+(const idVec3 &o) const { return idVec3(x + o.x, y + o.y, z + o.z); }
    idVec3 operator*(float s) const { return idVec3(x * s, y * s, z * s); }
    idVec3 &operator+=(const idVec3 &o) { x += o.x; y += o.y; z += o.z; return *this; }
    idVec3 &operator-=(const idVec3 &o) { x -= o.x; y -= o.y; z -= o.z; return *this; }
    float operator*(const idVec3 &o) const { return x * o.x + y * o.y + z * o.z; }
};

struct idAngles;
struct idMat3 {
    idAngles ToAngles() const;
    idMat3 Transpose() const { return {-pitch, -yaw, -roll}; }
    float pitch = 0, yaw = 0, roll = 0;
    idMat3 operator*(const idMat3 &o) const { return {pitch + o.pitch, yaw + o.yaw, roll + o.roll}; }
};
static idVec3 operator*(const idVec3 &v, const idMat3 &) { return v; }

struct idAngles {
    float pitch, yaw, roll;
    idAngles() : pitch(0), yaw(0), roll(0) {}
    idAngles(float p, float y, float r) : pitch(p), yaw(y), roll(r) {}
    idAngles operator-(const idAngles &o) const { return {pitch - o.pitch, yaw - o.yaw, roll - o.roll}; }
    void Normalize180() {}
    float Length() const { return std::sqrt(pitch * pitch + yaw * yaw + roll * roll); }
    idAngles operator*(float s) const { return idAngles(pitch * s, yaw * s, roll * s); }
    idAngles &operator*=(float s) { pitch *= s; yaw *= s; roll *= s; return *this; }
    idAngles &operator+=(const idAngles &o) { pitch += o.pitch; yaw += o.yaw; roll += o.roll; return *this; }
    idMat3 ToMat3() const { return {pitch, yaw, roll}; }
    idVec3 ToForward() const { return idVec3(1.0f, 0.0f, 0.0f); }
};

idAngles idMat3::ToAngles() const { return {pitch, yaw, roll}; }
static float Square(float x) { return x * x; }
struct Clock {
    int GetUserCmdHz() const { return 60; }
    float GetUserCmdMsecFloat() const { return 1000.f / 60; }
};
static Clock clockSource, *common = &clockSource;

struct FakeCVar {
    float val;
    bool GetBool() const { return val != 0; }
    float GetFloat() const { return val; }
};

namespace idMath {
static float Ceil(float x) { return std::ceil(x); }
static float ClampFloat(float lo, float hi, float v) { return v < lo ? lo : (v > hi ? hi : v); }
static float Lerp(float a, float b, float f) { return a + (b - a) * f; }
static float Sin(float a) { return std::sin(a); }
}

static float MS2SEC(int ms) { return static_cast<float>(ms) * 0.001f; }

struct FakeWeapon {
    idVec3 GetViewModelOffset() const { return {1, 2, -1}; }
    idAngles GetViewModelAngles() const { return idAngles(1.5f, -2.0f, 0.5f); }
};
struct FakePhysics {
    idVec3 GetGravityNormal() const { return idVec3(0.0f, 0.0f, -1.0f); }
};
struct idPlayer;
enum DemoState { DEMO_NONE, DEMO_PLAYING };
struct FakeGameLocal {
    DemoState demo = DEMO_NONE;
    DemoState GetDemoState() const { return demo; }
    idPlayer *localPlayer = nullptr;
    idPlayer *GetLocalPlayer() const { return localPlayer; }
    bool IsPresentationSceneActive() const { return true; }
    int GetMHz() const { return 60; }
    idMat3 InterpolatePresentationAxis(const idMat3 &a, const idMat3 &b, float t) const {
        return {a.pitch + (b.pitch - a.pitch) * t, a.yaw + (b.yaw - a.yaw) * t, a.roll + (b.roll - a.roll) * t};
    }
    bool isMultiplayer = true;
    int time = 1570;
};

static FakeCVar cl_gunBob{1.0f};
static FakeCVar g_gun_roll{0.25f};
static FakeCVar g_gun_yaw{-0.5f};
static FakeCVar g_gun_pitch{0.75f};
static FakeCVar g_mpWeaponAngleScale{1.0f};
static FakeWeapon weaponObj;
static FakeWeapon *weapon = &weaponObj;
static FakePhysics physicsObj;
static FakeGameLocal gameLocal;

static const int LAND_DEFLECT_TIME = 150;
static const int LAND_RETURN_TIME = 300;
static bool noclip = false;
static int bobCycle = 0;
static float xyspeed = 320.0f;
static float bobfracsin = 0.7f;
static int landTime = 1500;
static float landChange = -24.0f;
static idAngles viewAngles(0.0f, 0.0f, 0.0f);

static idVec3 GunAcceleratingOffset() { return idVec3(0.6f, -0.4f, 0.2f); }
static idAngles GunTurningOffset() { return idAngles(1.2f, -1.8f, 0.9f); }

static FakeCVar g_fov{90}, g_weaponFovEffect{}, g_gun_x{}, g_gun_y{}, g_gun_z{}, cl_gun_x{}, cl_gun_y{}, cl_gun_z{};
static FakeCVar g_presentationInterpolation{};
struct renderView_t {
    idVec3 vieworg;
    idMat3 viewaxis;
    int viewID = 4;
};
struct idPlayer {
    int entityNumber = 3, spectator = -1;
    bool spectating = false, steadyPresentation = false;
    idVec3 firstPersonViewOrigin{10, 20, 30};
    idMat3 firstPersonViewAxis;
    renderView_t *renderView = nullptr;
    bool presentationLookActive = false;
    bool CanInterpolatePresentationView() const { return g_presentationInterpolation.GetBool(); }
    float GetPresentationViewBlendFraction() const { return CanInterpolatePresentationView() ? 0.5f : 1; }
    void GetPresentationViewPos(idVec3 &origin, idMat3 &axis) const {
        origin = renderView->vieworg;
        axis = renderView->viewaxis;
    }
    void ApplyPresentationLookToView(idVec3 &, idMat3 &) const {}
    void ApplyPresentationLookToEyeAttachment(const idVec3 &, const idMat3 &, idVec3 &, idMat3 &) const;
    @STEADY_VIEW@
    void CalculateViewWeaponPos(idVec3 &, idMat3 &, const idVec3 *, const idMat3 *);
};

struct rvWeapon {
    idPlayer *owner;
    int presentationViewModelTime = -1;
    bool presentationViewModelCanInterpolate = false;
    idVec3 playerViewOrigin, viewModelOrigin;
    idMat3 playerViewAxis, viewModelAxis;
    idVec3 presentationPrevPlayerViewOrigin, presentationCurPlayerViewOrigin;
    idVec3 presentationPrevViewModelOrigin, presentationCurViewModelOrigin;
    idMat3 presentationPrevPlayerViewAxis, presentationCurPlayerViewAxis;
    idMat3 presentationPrevViewModelAxis, presentationCurViewModelAxis;
    void UpdatePresentationViewModelState(const idVec3 &, const idMat3 &, const idVec3 &, const idMat3 &);
    void GetPresentationViewModelTransform(idVec3 &, idMat3 &) const;
    void GetPresentationEye(idVec3 &, idMat3 &) const;
};

@PRODUCTION_GUNBOB_BLOCK@

static void RunCalc(float bobCvar, idVec3 &origin, idAngles &angles) {
    cl_gunBob.val = bobCvar;
    idPlayer player;
    idMat3 axis;
    player.CalculateViewWeaponPos(origin, axis, &player.firstPersonViewOrigin, &player.firstPersonViewAxis);
    angles = {axis.pitch, axis.yaw, axis.roll};
}

static void AssertNear(float actual, float expected, const char *label) {
    if (std::fabs(actual - expected) > 1e-4f) {
        std::fprintf(stderr, "FAIL %s: actual=%.6f expected=%.6f\n", label, actual, expected);
        std::exit(1);
    }
}

int main() {
    idVec3 o0, o05, o1, oNeg, oHigh;
    idAngles a0, a05, a1, aNeg, aHigh;
    RunCalc(0.0f, o0, a0);
    RunCalc(0.5f, o05, a05);
    RunCalc(1.0f, o1, a1);
    RunCalc(-2.0f, oNeg, aNeg);
    RunCalc(5.0f, oHigh, aHigh);

    AssertNear(o0.x, 11.0f, "static origin.x");
    AssertNear(o0.y, 22.0f, "static origin.y");
    AssertNear(o0.z, 29.0f, "static origin.z");
    AssertNear(a0.pitch, 2.25f, "static angles.pitch");
    AssertNear(a0.yaw, -2.5f, "static angles.yaw");
    AssertNear(a0.roll, 0.75f, "static angles.roll");

    if (std::fabs(o1.x - o0.x) < 0.1f || std::fabs(o1.z - o0.z) < 0.1f) {
        std::fprintf(stderr, "FAIL full bob did not displace origin\n");
        return 1;
    }
    if (std::fabs(a1.pitch - a0.pitch) < 0.1f || std::fabs(a1.yaw - a0.yaw) < 0.1f || std::fabs(a1.roll - a0.roll) < 0.1f) {
        std::fprintf(stderr, "FAIL full bob did not rotate weapon angles\n");
        return 1;
    }

    AssertNear(o05.x, 0.5f * (o0.x + o1.x), "half origin.x");
    AssertNear(o05.y, 0.5f * (o0.y + o1.y), "half origin.y");
    AssertNear(o05.z, 0.5f * (o0.z + o1.z), "half origin.z");
    AssertNear(a05.pitch, 0.5f * (a0.pitch + a1.pitch), "half angles.pitch");
    AssertNear(a05.yaw, 0.5f * (a0.yaw + a1.yaw), "half angles.yaw");
    AssertNear(a05.roll, 0.5f * (a0.roll + a1.roll), "half angles.roll");

    AssertNear(oNeg.x, o0.x, "clamped low origin.x");
    AssertNear(aNeg.pitch, a0.pitch, "clamped low angles.pitch");
    AssertNear(oHigh.x, o1.x, "clamped high origin.x");
    AssertNear(aHigh.pitch, a1.pitch, "clamped high angles.pitch");

    idPlayer player;
    renderView_t camera;
    gameLocal.localPlayer = &player;
    player.renderView = &camera;
    player.firstPersonViewAxis.pitch = 12;
    struct StairSample { float simulationZ, cameraZ; bool continuous; };
    const StairSample torment[] = {
        {-101.40f, -111.75f, false},
        {-172.76f, -187.19f, false},
        {-176.13f, -187.33f, true},
        {-178.08f, -187.37f, true},
    };
    float previousPitch = 0, previousHeight = 0;
    auto checkPose = [&](rvWeapon &gun, float eyeZ, float pitch, bool interpolating) {
        idVec3 baseline;
        idAngles angles;
        RunCalc(1, baseline, angles);
        const float expectedPitch = interpolating ? (previousPitch + angles.pitch) * 0.5f : angles.pitch;
        const float height = baseline.z - 30;
        const float expectedHeight = interpolating ? (previousHeight + height) * 0.5f : height;
        previousPitch = angles.pitch;
        previousHeight = height;
        gun.playerViewOrigin = player.firstPersonViewOrigin;
        gun.playerViewAxis = player.firstPersonViewAxis;
        player.CalculateViewWeaponPos(gun.viewModelOrigin, gun.viewModelAxis, &gun.playerViewOrigin, &gun.playerViewAxis);
        idVec3 origin = gun.viewModelOrigin;
        idMat3 axis = gun.viewModelAxis;
        if (gameLocal.demo == DEMO_NONE) {
            AssertNear(origin.z - gun.playerViewOrigin.z, height, "live pose relative to simulation eye");
            gun.UpdatePresentationViewModelState(gun.playerViewOrigin, gun.playerViewAxis, origin, axis);
            AssertNear(gun.presentationViewModelCanInterpolate, interpolating, "weapon interpolation path");
            gun.GetPresentationViewModelTransform(origin, axis);
            idVec3 lightEye;
            idMat3 lightAxis;
            gun.GetPresentationEye(lightEye, lightAxis);
            AssertNear(lightEye.z, eyeZ, "muzzle light eye");
        }
        AssertNear(origin.z - eyeZ, expectedHeight, "gun height relative to camera");
        AssertNear(axis.pitch - pitch, expectedPitch, "gun pitch relative to camera");
    };
    for (int demo = 1; demo >= 0; --demo) {
        gameLocal.demo = demo ? DEMO_PLAYING : DEMO_NONE;
        for (int interpolate = 0; interpolate <= 1; ++interpolate) {
            g_presentationInterpolation.val = interpolate;
            rvWeapon gun{};
            gun.owner = &player;
            player.steadyPresentation = true;
            camera.viewID = player.entityNumber + 1;
            gameLocal.time = 1570;
            float previousZ = 0;
            for (const auto &step : torment) {
                player.firstPersonViewOrigin.z = step.simulationZ;
                const bool blend = !demo && interpolate && step.continuous;
                camera.vieworg.z = blend ? (previousZ + step.cameraZ) * 0.5f : step.cameraZ;
                checkPose(gun, camera.vieworg.z, 0, blend);
                previousZ = step.cameraZ;
                gameLocal.time += 16;
            }
            gun.presentationViewModelTime = -1;
            camera.viewID = 0;
            checkPose(gun, player.firstPersonViewOrigin.z, 12, false);
            camera.viewID = player.entityNumber + 1;
            player.steadyPresentation = false;
            checkPose(gun, player.firstPersonViewOrigin.z, 12, false);
        }
    }

    std::printf("ok cl_gunBob-production-scaling\n");
    return 0;
}
