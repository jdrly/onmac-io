//----------------------------------------------------------------------------------
// File:        es3-kepler\FXAA/FXAA3_11.h (MSL port for q1mtl: FXAA_PC 1, FXAA_GREEN_AS_LUMA 1)
// SDK Version: v3.00
// Email:       gameworks@nvidia.com
// Site:        http://developer.nvidia.com/
//
// Copyright (c) 2014-2015, NVIDIA CORPORATION. All rights reserved.
//
// Redistribution and use in source and binary forms, with or without
// modification, are permitted provided that the following conditions
// are met:
//  * Redistributions of source code must retain the above copyright
//    notice, this list of conditions and the following disclaimer.
//  * Redistributions in binary form must reproduce the above copyright
//    notice, this list of conditions and the following disclaimer in the
//    documentation and/or other materials provided with the distribution.
//  * Neither the name of NVIDIA CORPORATION nor the names of its
//    contributors may be used to endorse or promote products derived
//    from this software without specific prior written permission.
//
// THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS ``AS IS'' AND ANY
// EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
// IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR
// PURPOSE ARE DISCLAIMED.  IN NO EVENT SHALL THE COPYRIGHT OWNER OR
// CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL,
// EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO,
// PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR
// PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY
// OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
// (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
// OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
//
//----------------------------------------------------------------------------------
// NVIDIA FXAA 3.11 by TIMOTHY LOTTES — Metal Shading Language port.

#ifndef Q1M_FXAA_METAL_H
#define Q1M_FXAA_METAL_H

#include "q1_common.h"

#define FXAA_PC            1
#define FXAA_GREEN_AS_LUMA 1

static inline float q1m_fxaa_luma(float4 rgba)
{
	return rgba.y;
}

static inline int q1m_fxaa_quality_ps(int preset)
{
	switch (preset) {
		case 10: case 20: return 3;
		case 11: case 21: return 4;
		case 12: case 22: return 5;
		case 13: case 23: return 6;
		case 14: case 24: return 7;
		case 15: case 25: return 8;
		case 26:          return 9;
		case 27:          return 10;
		case 28:          return 11;
		case 29: case 39: return 12;
		default:          return 5;
	}
}

constant float kFxaaQualitySteps[17][12] = {
	{ 1.5f, 3.0f, 12.0f, 12.0f, 12.0f, 12.0f, 12.0f, 12.0f, 12.0f, 12.0f, 12.0f, 12.0f },
	{ 1.0f, 1.5f,  3.0f, 12.0f, 12.0f, 12.0f, 12.0f, 12.0f, 12.0f, 12.0f, 12.0f, 12.0f },
	{ 1.0f, 1.5f,  2.0f,  4.0f, 12.0f, 12.0f, 12.0f, 12.0f, 12.0f, 12.0f, 12.0f, 12.0f },
	{ 1.0f, 1.5f,  2.0f,  2.0f,  4.0f, 12.0f, 12.0f, 12.0f, 12.0f, 12.0f, 12.0f, 12.0f },
	{ 1.0f, 1.5f,  2.0f,  2.0f,  2.0f,  4.0f, 12.0f, 12.0f, 12.0f, 12.0f, 12.0f, 12.0f },
	{ 1.0f, 1.5f,  2.0f,  2.0f,  2.0f,  2.0f,  4.0f, 12.0f, 12.0f, 12.0f, 12.0f, 12.0f },
	{ 1.5f, 2.0f,  8.0f,  8.0f,  8.0f,  8.0f,  8.0f,  8.0f,  8.0f,  8.0f,  8.0f,  8.0f },
	{ 1.0f, 1.5f,  2.0f,  8.0f,  8.0f,  8.0f,  8.0f,  8.0f,  8.0f,  8.0f,  8.0f,  8.0f },
	{ 1.0f, 1.5f,  2.0f,  2.0f,  8.0f,  8.0f,  8.0f,  8.0f,  8.0f,  8.0f,  8.0f,  8.0f },
	{ 1.0f, 1.5f,  2.0f,  2.0f,  2.0f,  8.0f,  8.0f,  8.0f,  8.0f,  8.0f,  8.0f,  8.0f },
	{ 1.0f, 1.5f,  2.0f,  2.0f,  2.0f,  3.0f,  8.0f,  8.0f,  8.0f,  8.0f,  8.0f,  8.0f },
	{ 1.0f, 1.5f,  2.0f,  2.0f,  2.0f,  2.0f,  4.0f,  8.0f,  8.0f,  8.0f,  8.0f,  8.0f },
	{ 1.0f, 1.5f,  2.0f,  2.0f,  2.0f,  2.0f,  2.0f,  4.0f,  8.0f,  8.0f,  8.0f,  8.0f },
	{ 1.0f, 1.5f,  2.0f,  2.0f,  2.0f,  2.0f,  2.0f,  2.0f,  4.0f,  8.0f,  8.0f,  8.0f },
	{ 1.0f, 1.5f,  2.0f,  2.0f,  2.0f,  2.0f,  2.0f,  2.0f,  2.0f,  4.0f,  8.0f,  8.0f },
	{ 1.0f, 1.5f,  2.0f,  2.0f,  2.0f,  2.0f,  2.0f,  2.0f,  2.0f,  2.0f,  4.0f,  8.0f },
	{ 1.0f, 1.0f,  1.0f,  1.0f,  1.0f,  1.5f,  2.0f,  2.0f,  2.0f,  2.0f,  4.0f,  8.0f }
};

static inline uint q1m_fxaa_preset_row(int preset)
{
	switch (preset) {
		case 10: return 0u;
		case 11: return 1u;
		case 12: return 2u;
		case 13: return 3u;
		case 14: return 4u;
		case 15: return 5u;
		case 20: return 6u;
		case 21: return 7u;
		case 22: return 8u;
		case 23: return 9u;
		case 24: return 10u;
		case 25: return 11u;
		case 26: return 12u;
		case 27: return 13u;
		case 28: return 14u;
		case 29: return 15u;
		case 39: return 16u;
		default: return 2u;
	}
}

static inline float q1m_fxaa_quality_step(int preset, int idx)
{
	return kFxaaQualitySteps[q1m_fxaa_preset_row(preset)][min(uint(idx), 11u)];
}

static inline float4 q1m_fxaa_pixel_shader(
	float2 pos,
	texture2d<float> tex,
	sampler samp,
	float2 fxaaQualityRcpFrame,
	float fxaaQualitySubpix,
	float fxaaQualityEdgeThreshold,
	float fxaaQualityEdgeThresholdMin,
	int preset)
{
	float2 posM = pos;
	float4 rgbyM = tex.sample(samp, posM, level(0.0f));
	float lumaM = q1m_fxaa_luma(rgbyM);
	float lumaS = q1m_fxaa_luma(tex.sample(samp, posM, level(0.0f), int2( 0,  1)));
	float lumaE = q1m_fxaa_luma(tex.sample(samp, posM, level(0.0f), int2( 1,  0)));
	float lumaN = q1m_fxaa_luma(tex.sample(samp, posM, level(0.0f), int2( 0, -1)));
	float lumaW = q1m_fxaa_luma(tex.sample(samp, posM, level(0.0f), int2(-1,  0)));

	float maxSM = max(lumaS, lumaM);
	float minSM = min(lumaS, lumaM);
	float maxESM = max(lumaE, maxSM);
	float minESM = min(lumaE, minSM);
	float maxWN = max(lumaN, lumaW);
	float minWN = min(lumaN, lumaW);
	float rangeMax = max(maxWN, maxESM);
	float rangeMin = min(minWN, minESM);
	float rangeMaxScaled = rangeMax * fxaaQualityEdgeThreshold;
	float range = rangeMax - rangeMin;
	float rangeMaxClamped = max(fxaaQualityEdgeThresholdMin, rangeMaxScaled);
	if (range <= rangeMaxClamped) {
		return rgbyM;
	}

	float lumaNW = q1m_fxaa_luma(tex.sample(samp, posM, level(0.0f), int2(-1, -1)));
	float lumaSE = q1m_fxaa_luma(tex.sample(samp, posM, level(0.0f), int2( 1,  1)));
	float lumaNE = q1m_fxaa_luma(tex.sample(samp, posM, level(0.0f), int2( 1, -1)));
	float lumaSW = q1m_fxaa_luma(tex.sample(samp, posM, level(0.0f), int2(-1,  1)));

	float lumaNS = lumaN + lumaS;
	float lumaWE = lumaW + lumaE;
	float subpixRcpRange = 1.0f / range;
	float subpixNSWE = lumaNS + lumaWE;
	float edgeHorz1 = (-2.0f * lumaM) + lumaNS;
	float edgeVert1 = (-2.0f * lumaM) + lumaWE;

	float lumaNESE = lumaNE + lumaSE;
	float lumaNWNE = lumaNW + lumaNE;
	float edgeHorz2 = (-2.0f * lumaE) + lumaNESE;
	float edgeVert2 = (-2.0f * lumaN) + lumaNWNE;

	float lumaNWSW = lumaNW + lumaSW;
	float lumaSWSE = lumaSW + lumaSE;
	float edgeHorz4 = (abs(edgeHorz1) * 2.0f) + abs(edgeHorz2);
	float edgeVert4 = (abs(edgeVert1) * 2.0f) + abs(edgeVert2);
	float edgeHorz3 = (-2.0f * lumaW) + lumaNWSW;
	float edgeVert3 = (-2.0f * lumaS) + lumaSWSE;
	float edgeHorz = abs(edgeHorz3) + edgeHorz4;
	float edgeVert = abs(edgeVert3) + edgeVert4;

	float subpixNWSWNESE = lumaNWSW + lumaNESE;
	float lengthSign = fxaaQualityRcpFrame.x;
	bool horzSpan = edgeHorz >= edgeVert;
	float subpixA = subpixNSWE * 2.0f + subpixNWSWNESE;

	if (!horzSpan) lumaN = lumaW;
	if (!horzSpan) lumaS = lumaE;
	if (horzSpan) lengthSign = fxaaQualityRcpFrame.y;
	float subpixB = (subpixA * (1.0f / 12.0f)) - lumaM;

	float gradientN = lumaN - lumaM;
	float gradientS = lumaS - lumaM;
	float lumaNN = lumaN + lumaM;
	float lumaSS = lumaS + lumaM;
	bool pairN = abs(gradientN) >= abs(gradientS);
	float gradient = max(abs(gradientN), abs(gradientS));
	if (pairN) lengthSign = -lengthSign;
	float subpixC = saturate(abs(subpixB) * subpixRcpRange);

	float2 posB = posM;
	float2 offNP;
	offNP.x = (!horzSpan) ? 0.0f : fxaaQualityRcpFrame.x;
	offNP.y = (horzSpan) ? 0.0f : fxaaQualityRcpFrame.y;
	if (!horzSpan) posB.x += lengthSign * 0.5f;
	if (horzSpan) posB.y += lengthSign * 0.5f;

	float step0 = q1m_fxaa_quality_step(preset, 0);
	float2 posN = posB - offNP * step0;
	float2 posP = posB + offNP * step0;
	float subpixD = ((-2.0f) * subpixC) + 3.0f;
	float lumaEndN = q1m_fxaa_luma(tex.sample(samp, posN, level(0.0f)));
	float subpixE = subpixC * subpixC;
	float lumaEndP = q1m_fxaa_luma(tex.sample(samp, posP, level(0.0f)));

	if (!pairN) lumaNN = lumaSS;
	float gradientScaled = gradient * 0.25f;
	float lumaMM = lumaM - lumaNN * 0.5f;
	float subpixF = subpixD * subpixE;
	bool lumaMLTZero = lumaMM < 0.0f;

	lumaEndN -= lumaNN * 0.5f;
	lumaEndP -= lumaNN * 0.5f;
	bool doneN = abs(lumaEndN) >= gradientScaled;
	bool doneP = abs(lumaEndP) >= gradientScaled;
	float step1 = q1m_fxaa_quality_step(preset, 1);
	if (!doneN) posN -= offNP * step1;
	bool doneNP = (!doneN) || (!doneP);
	if (!doneP) posP += offNP * step1;

	int ps = q1m_fxaa_quality_ps(preset);
	for (int s = 2; s < ps; ++s) {
		if (!doneNP) {
			break;
		}
		if (!doneN) lumaEndN = q1m_fxaa_luma(tex.sample(samp, posN, level(0.0f))) - lumaNN * 0.5f;
		if (!doneP) lumaEndP = q1m_fxaa_luma(tex.sample(samp, posP, level(0.0f))) - lumaNN * 0.5f;
		doneN = abs(lumaEndN) >= gradientScaled;
		doneP = abs(lumaEndP) >= gradientScaled;
		float stepK = q1m_fxaa_quality_step(preset, s);
		if (!doneN) posN -= offNP * stepK;
		doneNP = (!doneN) || (!doneP);
		if (!doneP) posP += offNP * stepK;
	}

	float dstN = horzSpan ? (posM.x - posN.x) : (posM.y - posN.y);
	float dstP = horzSpan ? (posP.x - posM.x) : (posP.y - posM.y);

	bool goodSpanN = (lumaEndN < 0.0f) != lumaMLTZero;
	float spanLength = dstP + dstN;
	bool goodSpanP = (lumaEndP < 0.0f) != lumaMLTZero;
	float spanLengthRcp = 1.0f / spanLength;

	bool directionN = dstN < dstP;
	float dst = min(dstN, dstP);
	bool goodSpan = directionN ? goodSpanN : goodSpanP;
	float subpixG = subpixF * subpixF;
	float pixelOffset = (dst * (-spanLengthRcp)) + 0.5f;
	float subpixH = subpixG * fxaaQualitySubpix;

	float pixelOffsetGood = goodSpan ? pixelOffset : 0.0f;
	float pixelOffsetSubpix = max(pixelOffsetGood, subpixH);
	if (!horzSpan) posM.x += pixelOffsetSubpix * lengthSign;
	if (horzSpan) posM.y += pixelOffsetSubpix * lengthSign;

	return float4(tex.sample(samp, posM, level(0.0f)).xyz, lumaM);
}

#ifndef Q1M_FXAA_INCLUDE_ONLY
Q1M_FC_DECL(int, post_fxaa, Q1M_FC_POST_FXAA);

fragment float4 fxaa_fs(
	Q1M_PostVaryings in             [[stage_in]],
	constant Q1M_FrameConstants &fc [[buffer(Q1M_BUF_FRAME_CONSTANTS)]],
	texture2d<float> baseTex        [[texture(Q1M_TEX_POST_BASE)]],
	sampler fxaaSamp                [[sampler(Q1M_SAMP_LINEAR_CLAMP)]])
{
	const int fxaaPreset = Q1M_FC_VAL(post_fxaa, 12);
	if (fxaaPreset <= 0) {
		return baseTex.sample(fxaaSamp, in.texCoord);
	}
	return q1m_fxaa_pixel_shader(
		in.texCoord,
		baseTex,
		fxaaSamp,
		float2(fc.r_inv_width, fc.r_inv_height),
		0.75f,
		0.166f,
		0.0f,
		fxaaPreset
	);
}
#endif

#endif
