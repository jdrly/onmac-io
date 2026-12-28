/*
Copyright (C) 2026 QL on Mac contributors

This program is free software; you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation; either version 2 of the License, or
(at your option) any later version.
*/

#pragma once

#import <Metal/Metal.h>

#include <stdbool.h>
#include <stdint.h>

#include "q2m_variants.h"

static inline bool q2m_vs_uses_fc(q2m_vs_t vs)
{
    return vs != Q2M_VS_FULLSCREEN;
}

static inline bool q2m_fs_uses_fc(q2m_fs_t fs)
{
    return fs == Q2M_FS_MAIN || fs == Q2M_FS_CLEAR;
}

static inline MTLFunctionConstantValues *q2m_make_fc_values(uint32_t fcMask)
{
    MTLFunctionConstantValues *fcs = [MTLFunctionConstantValues new];
    for (NSUInteger i = 0; i < Q2M_FC_COUNT; i++) {
        bool val = (fcMask & Q2M_FC_BIT(i)) != 0;
        [fcs setConstantValue:&val type:MTLDataTypeBool atIndex:i];
    }
    return fcs;
}

static inline void q2m_set_attr(MTLVertexDescriptor *vd, NSUInteger idx, MTLVertexFormat fmt,
                         NSUInteger off, NSUInteger buf)
{
    vd.attributes[idx].format = fmt;
    vd.attributes[idx].offset = off;
    vd.attributes[idx].bufferIndex = buf;
}

static inline void q2m_set_layout(MTLVertexDescriptor *vd, NSUInteger buf, NSUInteger stride)
{
    vd.layouts[buf].stride = stride;
    vd.layouts[buf].stepFunction = MTLVertexStepFunctionPerVertex;
    vd.layouts[buf].stepRate = 1;
}

static inline MTLVertexDescriptor *q2m_make_vertex_desc(q2m_layout_t layout)
{
    if (layout == Q2M_LAYOUT_NONE || layout == Q2M_LAYOUT_VA_NONE)
        return nil;

    MTLVertexDescriptor *vd = [MTLVertexDescriptor vertexDescriptor];

    switch (layout) {
    case Q2M_LAYOUT_VA_2D:
        q2m_set_attr(vd, 0, MTLVertexFormatFloat2, 0, 0);
        q2m_set_attr(vd, 1, MTLVertexFormatFloat2, 8, 0);
        q2m_set_attr(vd, 3, MTLVertexFormatUChar4Normalized, 16, 0);
        q2m_set_layout(vd, 0, 20);
        break;
    case Q2M_LAYOUT_VA_3D:
        q2m_set_attr(vd, 0, MTLVertexFormatFloat3, 0, 0);
        q2m_set_attr(vd, 1, MTLVertexFormatFloat2, 16, 0);
        q2m_set_attr(vd, 2, MTLVertexFormatFloat2, 24, 0);
        q2m_set_attr(vd, 3, MTLVertexFormatUChar4Normalized, 12, 0);
        q2m_set_layout(vd, 0, 32);
        break;
    case Q2M_LAYOUT_VA_SPRITE:
        q2m_set_attr(vd, 0, MTLVertexFormatFloat3, 0, 0);
        q2m_set_attr(vd, 1, MTLVertexFormatFloat2, 12, 0);
        q2m_set_layout(vd, 0, 20);
        break;
    case Q2M_LAYOUT_VA_EFFECT:
        q2m_set_attr(vd, 0, MTLVertexFormatFloat3, 0, 0);
        q2m_set_attr(vd, 1, MTLVertexFormatFloat2, 12, 0);
        q2m_set_attr(vd, 3, MTLVertexFormatUChar4Normalized, 20, 0);
        q2m_set_layout(vd, 0, 24);
        break;
    case Q2M_LAYOUT_VA_NULLMODEL:
        q2m_set_attr(vd, 0, MTLVertexFormatFloat3, 0, 0);
        q2m_set_attr(vd, 1, MTLVertexFormatFloat2, 0, 0);
        q2m_set_attr(vd, 3, MTLVertexFormatUChar4Normalized, 12, 0);
        q2m_set_layout(vd, 0, 16);
        break;
    case Q2M_LAYOUT_VA_OCCLUDE:
        q2m_set_attr(vd, 0, MTLVertexFormatFloat3, 0, 0);
        q2m_set_attr(vd, 1, MTLVertexFormatFloat2, 0, 0);
        q2m_set_attr(vd, 3, MTLVertexFormatUChar4Normalized, 0, 0);
        q2m_set_layout(vd, 0, 12);
        break;
    case Q2M_LAYOUT_VA_POSTPROCESS:
        q2m_set_attr(vd, 0, MTLVertexFormatFloat2, 0, 0);
        q2m_set_attr(vd, 1, MTLVertexFormatFloat2, 8, 0);
        q2m_set_layout(vd, 0, 16);
        break;
    case Q2M_LAYOUT_VA_MESH_SHADE:
        q2m_set_attr(vd, 0, MTLVertexFormatFloat3, 0, 0);
        q2m_set_attr(vd, 1, MTLVertexFormatFloat2, 0, 0);
        q2m_set_attr(vd, 3, MTLVertexFormatFloat4, 16, 0);
        q2m_set_layout(vd, 0, 32);
        break;
    case Q2M_LAYOUT_VA_MESH_FLAT:
        q2m_set_attr(vd, 0, MTLVertexFormatFloat3, 0, 0);
        q2m_set_attr(vd, 1, MTLVertexFormatFloat2, 0, 0);
        q2m_set_attr(vd, 3, MTLVertexFormatUChar4Normalized, 0, 0);
        q2m_set_layout(vd, 0, 16);
        break;
    case Q2M_LAYOUT_MD2_STATIC:
        q2m_set_attr(vd, 0, MTLVertexFormatFloat2, 0, 0);
        q2m_set_attr(vd, 1, MTLVertexFormatShort4, 0, 1);
        q2m_set_layout(vd, 0, 8);
        q2m_set_layout(vd, 1, 8);
        break;
    case Q2M_LAYOUT_MD2_LERP:
        q2m_set_attr(vd, 0, MTLVertexFormatFloat2, 0, 0);
        q2m_set_attr(vd, 1, MTLVertexFormatShort4, 0, 1);
        q2m_set_attr(vd, 2, MTLVertexFormatShort4, 0, 2);
        q2m_set_layout(vd, 0, 8);
        q2m_set_layout(vd, 1, 8);
        q2m_set_layout(vd, 2, 8);
        break;
    case Q2M_LAYOUT_MD5:
        q2m_set_attr(vd, 0, MTLVertexFormatFloat2, 0, 0);
        q2m_set_attr(vd, 1, MTLVertexFormatFloat3, 0, 1);
        q2m_set_attr(vd, 2, MTLVertexFormatUShort2, 12, 1);
        q2m_set_layout(vd, 0, 8);
        q2m_set_layout(vd, 1, 16);
        break;
    default:
        return nil;
    }

    return vd;
}

static inline void q2m_configure_color_attachment(MTLRenderPipelineColorAttachmentDescriptor *att,
                                           MTLPixelFormat fmt, q2m_blend_t blend,
                                           MTLColorWriteMask wmask)
{
    att.pixelFormat = fmt;
    att.writeMask = wmask;

    switch (blend) {
    case Q2M_BLEND_NONE:
        att.blendingEnabled = NO;
        break;
    case Q2M_BLEND_BLEND:
        att.blendingEnabled = YES;
        att.sourceRGBBlendFactor = MTLBlendFactorSourceAlpha;
        att.destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
        att.sourceAlphaBlendFactor = MTLBlendFactorSourceAlpha;
        att.destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
        break;
    case Q2M_BLEND_ADD:
        att.blendingEnabled = YES;
        att.sourceRGBBlendFactor = MTLBlendFactorSourceAlpha;
        att.destinationRGBBlendFactor = MTLBlendFactorOne;
        att.sourceAlphaBlendFactor = MTLBlendFactorSourceAlpha;
        att.destinationAlphaBlendFactor = MTLBlendFactorOne;
        break;
    case Q2M_BLEND_MODULATE:
        att.blendingEnabled = YES;
        att.sourceRGBBlendFactor = MTLBlendFactorDestinationColor;
        att.destinationRGBBlendFactor = MTLBlendFactorOne;
        att.sourceAlphaBlendFactor = MTLBlendFactorDestinationColor;
        att.destinationAlphaBlendFactor = MTLBlendFactorOne;
        break;
    }
}

static inline MTLRenderPipelineDescriptor *q2m_build_pso_descriptor(q2m_pso_key_t key,
                                                                    id<MTLFunction> vs, id<MTLFunction> fs,
                                                                    MTLPixelFormat colorFormat,
                                                                    MTLPixelFormat depthFormat)
{
    MTLRenderPipelineDescriptor *desc = [MTLRenderPipelineDescriptor new];
    desc.vertexFunction = vs;
    desc.fragmentFunction = fs;
    desc.vertexDescriptor = q2m_make_vertex_desc((q2m_layout_t)key.layout);
    desc.rasterSampleCount = key.samples ? (NSUInteger)key.samples : 1u;

    MTLColorWriteMask wmask = (key.wmask == 0) ? MTLColorWriteMaskNone : MTLColorWriteMaskAll;
    q2m_configure_color_attachment(desc.colorAttachments[0], colorFormat, (q2m_blend_t)key.blend, wmask);

    if (key.target == Q2M_TGT_SCENE_BLOOM) {
        MTLColorWriteMask bmask = (key.fc & Q2M_FC_BIT(Q2M_FC_BLOOM_GEN)) ? wmask : MTLColorWriteMaskNone;
        q2m_configure_color_attachment(desc.colorAttachments[1], colorFormat, (q2m_blend_t)key.blend, bmask);
    }

    if (key.target != Q2M_TGT_QUARTER_0 && key.target != Q2M_TGT_QUARTER_1 && key.target != Q2M_TGT_PRESENT) {
        desc.depthAttachmentPixelFormat = depthFormat;
        desc.stencilAttachmentPixelFormat = depthFormat;
    }

    return desc;
}
