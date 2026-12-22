#ifndef IWMTL_NOISE_H
#define IWMTL_NOISE_H

static inline float bayer(float2 position)
{
    uint2 cell = uint2(position) & 15;
    uint bits = (cell.y ^ cell.x) | cell.x << 8;
    bits = (bits ^ bits << 2) & 0x3333;
    bits = (bits ^ bits << 1) & 0x5555;
    bits |= bits >> 7;
    return float(reverse_bits(bits) >> 24) / 256;
}

static inline float white(uint2 cell)
{
    uint hash = cell.x * 0x9e3779b1u ^ cell.y * 0x85ebca77u;
    hash = (hash ^ hash >> 15) * 0x2c1b3c6du;
    return float((hash ^ hash >> 12) >> 8) / 16777216;
}

static inline float peaked(float value)
{
    float centered = value * 2 - 1, size = 1 - sqrt(abs(centered));
    return centered < 0 ? size : -size;
}

static inline float3 grain(float3 color, float noise)
{
    color = sqrt(color) + noise;
    return color * color;
}

#endif
