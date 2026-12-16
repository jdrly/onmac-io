/*
 * lighting.metal - Dynamic lightmap compute kernel (mirrors ezQuake lighting.compute.glsl, 4x4 threadgroup).
 * License: GPL-2.0-or-later
 */

#include "q1_common.h"

kernel void lighting_cs(
	uint3 gid                                                         [[thread_position_in_grid]],
	constant Q1M_FrameConstants &fc                                   [[buffer(Q1M_BUF_FRAME_CONSTANTS)]],
	device const Q1M_ModelSurface *surfaces                           [[buffer(Q1M_BUF_SURFACES)]],
	device const uint *dlightstyles                                   [[buffer(Q1M_BUF_LIGHTSTYLES)]],
	device const uint *surfaces_to_light                              [[buffer(Q1M_BUF_SURFACES_LIGHT)]],
	constant Q1M_LightingUniforms &u                                  [[buffer(Q1M_BUF_PUSH_CONSTANTS)]],
	texture2d_array<uint, access::read> sourceBlocklights             [[texture(Q1M_TEX_LIGHT_SRC_BLOCKLIGHTS)]],
	texture2d_array<half, access::write> destinationLightmap          [[texture(Q1M_TEX_LIGHT_DST_LIGHTMAP)]],
	texture2d_array<int, access::read> sourceLightmapData             [[texture(Q1M_TEX_LIGHT_SRC_DATA)]])
{
	uint layer = gid.z + uint(u.firstLightmap);
	if (gid.x >= destinationLightmap.get_width() ||
		gid.y >= destinationLightmap.get_height() ||
		layer >= destinationLightmap.get_array_size()) {
		return;
	}

	uint4 blocklight = sourceBlocklights.read(gid.xy, layer);
	int4 srcData = sourceLightmapData.read(gid.xy, layer);

	int surfaceNumber = srcData.x;
	if (surfaceNumber < 0) {
		return;
	}

	uint surfIdx = uint(surfaceNumber);
	if ((surfaces_to_light[surfIdx / 32u] & (1u << (surfIdx % 32u))) == 0u) {
		return;
	}

	float sdelta = float(srcData.y);
	float tdelta = float(srcData.z);
	uint4 mapIndexes = uint4(
		(blocklight.a >> 24u) & 0xFFu,
		(blocklight.a >> 16u) & 0xFFu,
		(blocklight.a >> 8u)  & 0xFFu,
		(blocklight.a >> 0u)  & 0xFFu
	);
	blocklight.a = 0u;

	float4 plane = surfaces[surfIdx].normal;
	float4 planeMins0 = surfaces[surfIdx].vecs0;
	float4 planeMins1 = surfaces[surfIdx].vecs1;

	float vlen0 = planeMins0.w;
	float vlen1 = planeMins1.w;

	float4 baseLightmap = float4(0.0f);
	if (mapIndexes.w < uint(Q1M_MAX_LIGHTSTYLES)) {
		baseLightmap = float4((blocklight & 0xFFu) * dlightstyles[mapIndexes.w]);
		if (mapIndexes.z < uint(Q1M_MAX_LIGHTSTYLES)) {
			blocklight >>= 8u;
			baseLightmap += float4((blocklight & 0xFFu) * dlightstyles[mapIndexes.z]);
			if (mapIndexes.y < uint(Q1M_MAX_LIGHTSTYLES)) {
				blocklight >>= 8u;
				baseLightmap += float4((blocklight & 0xFFu) * dlightstyles[mapIndexes.y]);
				if (mapIndexes.x < uint(Q1M_MAX_LIGHTSTYLES)) {
					blocklight >>= 8u;
					baseLightmap += float4((blocklight & 0xFFu) * dlightstyles[mapIndexes.x]);
				}
			}
		}
	}
	baseLightmap *= (1.0f / (256.0f * 256.0f));

	int numLights = min(fc.lightsActive, Q1M_MAX_DLIGHTS);
	for (int i = 0; i < numLights; ++i) {
		float dist = dot(fc.lightPositions[i].xyz, plane.xyz) - plane.w;
		float rad = fc.lightPositions[i].w - abs(dist);
		float minlight = fc.lightColors[i].w;

		if (rad >= minlight) {
			minlight = rad - minlight;

			float3 impact = fc.lightPositions[i].xyz - plane.xyz * dist;
			float2 local = float2(dot(impact, planeMins0.xyz), dot(impact, planeMins1.xyz));

			int sd = int(abs(local.x - sdelta) * vlen0);
			int td = int(abs(local.y - tdelta) * vlen1);
			int idist = (sd > td) ? (sd + (td >> 1)) : (td + (sd >> 1));

			if (float(idist) < minlight) {
				float increase = (rad - float(idist)) / 128.0f;
				baseLightmap.r += increase * fc.lightColors[i].r;
				baseLightmap.g += increase * fc.lightColors[i].g;
				baseLightmap.b += increase * fc.lightColors[i].b;
			}
		}
	}

	baseLightmap *= fc.lightScale;
	baseLightmap /= max(1.0f, max(baseLightmap.r, max(baseLightmap.g, baseLightmap.b)));
	baseLightmap.a = 1.0f;

	destinationLightmap.write(half4(baseLightmap), gid.xy, layer);
}
