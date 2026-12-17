#include <cmath>
#include <cstdio>
#include <cstdlib>

struct idVec3 {
    float x, y, z;
    idVec3() : x(0), y(0), z(0) {}
    idVec3(float a, float b, float c) : x(a), y(b), z(c) {}
    idVec3 operator+(const idVec3 &o) const { return idVec3(x + o.x, y + o.y, z + o.z); }
    idVec3 operator*(float s) const { return idVec3(x * s, y * s, z * s); }
    idVec3 &operator-=(const idVec3 &o) { x -= o.x; y -= o.y; z -= o.z; return *this; }
    float operator*(const idVec3 &o) const { return x * o.x + y * o.y + z * o.z; }
};

struct idMat3 {
    idVec3 operator*(const idVec3 &v) const { return v; }
};
static idVec3 operator*(const idVec3 &v, const idMat3 &) { return v; }

struct idAngles {
    float pitch, yaw, roll;
    idAngles() : pitch(0), yaw(0), roll(0) {}
    idAngles(float p, float y, float r) : pitch(p), yaw(y), roll(r) {}
    idAngles operator*(float s) const { return idAngles(pitch * s, yaw * s, roll * s); }
    idAngles &operator*=(float s) { pitch *= s; yaw *= s; roll *= s; return *this; }
    idAngles &operator+=(const idAngles &o) { pitch += o.pitch; yaw += o.yaw; roll += o.roll; return *this; }
    idVec3 ToForward() const { return idVec3(1.0f, 0.0f, 0.0f); }
};

struct FakeCVar {
    float val;
    float GetFloat() const { return val; }
};

namespace idMath {
static float ClampFloat(float lo, float hi, float v) { return v < lo ? lo : (v > hi ? hi : v); }
static float Lerp(float a, float b, float f) { return a + (b - a) * f; }
static float Sin(float a) { return std::sin(a); }
}

static float MS2SEC(int ms) { return static_cast<float>(ms) * 0.001f; }

struct FakeWeapon {
    idAngles GetViewModelAngles() const { return idAngles(1.5f, -2.0f, 0.5f); }
};
struct FakePhysics {
    idVec3 GetGravityNormal() const { return idVec3(0.0f, 0.0f, -1.0f); }
};
struct FakeGameLocal {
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

static void RunCalc(float bobCvar, idVec3 &origin, idAngles &angles) {
    cl_gunBob.val = bobCvar;
    const idVec3 viewOrigin(10.0f, 20.0f, 30.0f);
    const idMat3 viewAxis;
    const idVec3 gunpos(1.0f, 2.0f, -1.0f);
    float scale = 0.0f;
    float fracsin = 0.0f;
    int delta = 0;
@PRODUCTION_GUNBOB_BLOCK@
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

    std::printf("ok cl_gunBob-production-scaling\n");
    return 0;
}
