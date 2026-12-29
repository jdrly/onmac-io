/*
Copyright (C) 2026 QL on Mac contributors

This program is free software; you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation; either version 2 of the License, or
(at your option) any later version.
*/

#include "q2m_local.h"

static MTLScissorRect q2m_clamp_scissor(int32_t x, int32_t y, int32_t w, int32_t h,
                                        uint32_t fbW, uint32_t fbH, BOOL *outEmpty)
{
    if (w <= 0 || h <= 0 || fbW == 0 || fbH == 0) {
        if (outEmpty)
            *outEmpty = YES;
        return (MTLScissorRect){ 0, 0, 0, 0 };
    }
    int64_t x0 = x < 0 ? 0 : (int64_t)x;
    int64_t y0 = y < 0 ? 0 : (int64_t)y;
    int64_t x1 = (int64_t)x + (int64_t)w;
    int64_t y1 = (int64_t)y + (int64_t)h;
    if (x1 > (int64_t)fbW)
        x1 = (int64_t)fbW;
    if (y1 > (int64_t)fbH)
        y1 = (int64_t)fbH;
    if (x0 >= (int64_t)fbW || y0 >= (int64_t)fbH || x1 <= x0 || y1 <= y0) {
        if (outEmpty)
            *outEmpty = YES;
        return (MTLScissorRect){ 0, 0, 0, 0 };
    }
    if (outEmpty)
        *outEmpty = NO;
    return (MTLScissorRect){
        (NSUInteger)x0, (NSUInteger)y0,
        (NSUInteger)(x1 - x0), (NSUInteger)(y1 - y0)
    };
}

static MTLPrimitiveType q2m_mtl_prim(uint8_t prim)
{
    switch ((q2m_prim_t)prim) {
    case Q2M_PRIM_TRISTRIP:  return MTLPrimitiveTypeTriangleStrip;
    case Q2M_PRIM_LINES:     return MTLPrimitiveTypeLine;
    case Q2M_PRIM_TRIANGLES:
    default:                 return MTLPrimitiveTypeTriangle;
    }
}

static uint32_t q2m_layout_stream_count(q2m_layout_t layout)
{
    switch (layout) {
    case Q2M_LAYOUT_NONE:
    case Q2M_LAYOUT_VA_NONE:
        return 0u;
    case Q2M_LAYOUT_MD2_STATIC:
    case Q2M_LAYOUT_MD5:
        return 2u;
    case Q2M_LAYOUT_MD2_LERP:
        return 3u;
    default:
        return 1u;
    }
}

static void q2m_depth_range_bounds(uint8_t drange, double *outNear, double *outFar)
{
    switch (drange) {
    case Q2M_DEPTH_RANGE_HACK:
        *outNear = 0.0;
        *outFar = 0.25;
        break;
    case Q2M_DEPTH_RANGE_OUTLINES:
        *outNear = 0.0;
        *outFar = 0.0;
        break;
    case Q2M_DEPTH_RANGE_FULL:
    default:
        *outNear = 0.0;
        *outFar = 1.0;
        break;
    }
}

typedef struct {
    __unsafe_unretained id<MTLBuffer> buf;
    uint32_t                          off;
} Q2mBoundBuffer;

static void q2m_bind_vertex_buffer(id<MTLRenderCommandEncoder> enc, Q2mBoundBuffer *bound,
                                   id<MTLBuffer> buf, uint32_t off, NSUInteger idx)
{
    if (bound->buf != buf)
        [enc setVertexBuffer:buf offset:(NSUInteger)off atIndex:idx];
    else if (bound->off != off)
        [enc setVertexBufferOffset:(NSUInteger)off atIndex:idx];
    bound->buf = buf;
    bound->off = off;
}

static void q2m_bind_fragment_buffer(id<MTLRenderCommandEncoder> enc, Q2mBoundBuffer *bound,
                                     id<MTLBuffer> buf, uint32_t off, NSUInteger idx)
{
    if (bound->buf != buf)
        [enc setFragmentBuffer:buf offset:(NSUInteger)off atIndex:idx];
    else if (bound->off != off)
        [enc setFragmentBufferOffset:(NSUInteger)off atIndex:idx];
    bound->buf = buf;
    bound->off = off;
}

static void q2m_clear_depth_stencil(MTLRenderPassDescriptor *rpd, id<MTLTexture> tex)
{
    rpd.depthAttachment.texture = tex;
    rpd.depthAttachment.loadAction = MTLLoadActionClear;
    rpd.depthAttachment.clearDepth = 1.0;
    rpd.depthAttachment.storeAction = MTLStoreActionDontCare;
    rpd.stencilAttachment.texture = tex;
    rpd.stencilAttachment.loadAction = MTLLoadActionClear;
    rpd.stencilAttachment.clearStencil = 0;
    rpd.stencilAttachment.storeAction = MTLStoreActionDontCare;
}

static void q2m_set_color_target(MTLRenderPassColorAttachmentDescriptor *att, id<MTLTexture> tex,
                                 id<MTLTexture> msaaTex)
{
    att.texture = msaaTex ? msaaTex : tex;
    att.resolveTexture = msaaTex ? tex : nil;
    att.storeAction = msaaTex ? MTLStoreActionMultisampleResolve : MTLStoreActionStore;
}

static void q2m_clear_color(MTLRenderPassColorAttachmentDescriptor *att, MTLClearColor color)
{
    att.loadAction = MTLLoadActionClear;
    att.clearColor = color;
}

static BOOL q2m_encode_inplace_tile_gamma(Q2mRuntime *m, id<MTLRenderCommandEncoder> enc,
                                          uint32_t w, uint32_t h)
{
    q2m_pso_key_t key;
    memset(&key, 0, sizeof(key));
    key.vs = Q2M_VS_FULLSCREEN;
    key.fs = Q2M_FS_TILE_GAMMA;
    key.wmask = 0xfu;
    key.layout = Q2M_LAYOUT_NONE;
    key.blend = Q2M_BLEND_NONE;
    key.target = Q2M_TGT_FRAME;
    key.samples = 1u;

    id<MTLRenderPipelineState> pso = q2m_pipeline_get_pso(m, key, YES);
    if (!pso)
        return NO;

    id<MTLDepthStencilState> dss = q2m_pipeline_get_dss(m, Q2M_DSS_NO_TEST_NO_WRITE);
    MTLViewport vp = { 0.0, 0.0, (double)w, (double)h, 0.0, 1.0 };
    MTLScissorRect sr = { 0, 0, (NSUInteger)w, (NSUInteger)h };
    [enc setViewport:vp];
    [enc setScissorRect:sr];
    [enc setRenderPipelineState:pso];
    if (dss)
        [enc setDepthStencilState:dss];
    [enc setCullMode:MTLCullModeNone];
    [enc setTriangleFillMode:MTLTriangleFillModeFill];
    [enc setDepthBias:0.0f slopeScale:0.0f clamp:0.0f];
    [enc setFragmentBytes:m->gammaLutFloat length:sizeof(m->gammaLutFloat) atIndex:6];
    [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    return YES;
}

static BOOL q2m_encode_fallback_gamma(Q2mRuntime *m, id<MTLCommandBuffer> cb, uint32_t slot,
                                      Q2mEncodeStats *stats)
{
    id<MTLTexture> src = m->frameColor[slot];
    id<MTLTexture> dst = q2m_ensure_present_color(m, slot);
    if (!src || !dst)
        return NO;

    q2m_pso_key_t key;
    memset(&key, 0, sizeof(key));
    key.vs = Q2M_VS_FULLSCREEN;
    key.fs = Q2M_FS_GAMMA_FALLBACK;
    key.wmask = 0xfu;
    key.layout = Q2M_LAYOUT_NONE;
    key.blend = Q2M_BLEND_NONE;
    key.target = Q2M_TGT_PRESENT;
    key.samples = 1u;

    id<MTLRenderPipelineState> pso = q2m_pipeline_get_pso(m, key, YES);
    id<MTLSamplerState> smp = q2m_pipeline_get_sampler(m, Q2M_SAMPLER_NEAREST_CLAMP_NOMIP);
    if (!pso || !smp)
        return NO;

    MTLRenderPassDescriptor *rpd = [MTLRenderPassDescriptor renderPassDescriptor];
    rpd.colorAttachments[0].texture = dst;
    rpd.colorAttachments[0].loadAction = MTLLoadActionDontCare;
    rpd.colorAttachments[0].storeAction = MTLStoreActionStore;

    id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rpd];
    if (!enc) {
        atomic_store(&m->hadError, true);
        return NO;
    }
    enc.label = @"q2m.pass.gammaFallback";

    MTLViewport vp = { 0.0, 0.0, (double)dst.width, (double)dst.height, 0.0, 1.0 };
    MTLScissorRect sr = { 0, 0, dst.width, dst.height };
    [enc setViewport:vp];
    [enc setScissorRect:sr];
    [enc setRenderPipelineState:pso];
    [enc setCullMode:MTLCullModeNone];
    [enc setTriangleFillMode:MTLTriangleFillModeFill];
    [enc setFragmentTexture:src atIndex:0];
    [enc setFragmentSamplerState:smp atIndex:0];
    [enc setFragmentBytes:m->gammaLutFloat length:sizeof(m->gammaLutFloat) atIndex:6];
    [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [enc endEncoding];

    stats->encoders++;
    stats->renderEncoders++;
    stats->gammaFallbackApplied = YES;
    m->slotPresentTex[slot] = dst;
    return YES;
}

static BOOL q2m_configure_render_pass(Q2mRuntime *m, uint32_t slot, const q2m_segment_t *seg,
                                      BOOL frameTouched, BOOL hasLaterFrameSeg,
                                      BOOL pendingClear, const float pendingRgba[4],
                                      id<MTLTexture> frameMsaaTex,
                                      MTLRenderPassDescriptor *rpd,
                                      uint32_t *outW, uint32_t *outH, BOOL *outHasDepth, BOOL *outHasVis)
{
    BOOL wantClear = seg->clear_color ? YES : pendingClear;
    const float *clearSrc = seg->clear_color ? seg->clear_rgba : pendingRgba;
    MTLClearColor cc = wantClear
        ? MTLClearColorMake(clearSrc[0], clearSrc[1], clearSrc[2], clearSrc[3])
        : MTLClearColorMake(0.0, 0.0, 0.0, 1.0);
    *outHasVis = NO;

    switch (seg->target) {
    case Q2M_TGT_FRAME: {
        id<MTLTexture> colorTarget = m->frameColor[slot];
        BOOL msaa = m->msaaSamples > 1;
        if (!colorTarget || !m->depthTex || (msaa && !frameMsaaTex))
            return NO;
        q2m_set_color_target(rpd.colorAttachments[0], colorTarget, msaa ? frameMsaaTex : nil);
        if (msaa && hasLaterFrameSeg)
            rpd.colorAttachments[0].storeAction = MTLStoreActionStoreAndMultisampleResolve;
        if (wantClear || !frameTouched)
            q2m_clear_color(rpd.colorAttachments[0], cc);
        else
            rpd.colorAttachments[0].loadAction = MTLLoadActionLoad;
        q2m_clear_depth_stencil(rpd, m->depthTex);
        if (seg->has_occlusion_queries && m->visBuf[slot]) {
            rpd.visibilityResultBuffer = m->visBuf[slot];
            *outHasVis = YES;
        }
        *outW = m->width;
        *outH = m->height;
        *outHasDepth = YES;
        return YES;
    }
    case Q2M_TGT_SCENE:
    case Q2M_TGT_SCENE_BLOOM: {
        if (!m->postSceneColor)
            return NO;
        if (seg->target == Q2M_TGT_SCENE_BLOOM && !m->postBloomColor)
            return NO;
        id<MTLTexture> depthTarget = (m->postDepthTex &&
                                      m->postDepthTex.width == m->postSceneColor.width &&
                                      m->postDepthTex.height == m->postSceneColor.height)
            ? m->postDepthTex : m->depthTex;
        if (!depthTarget ||
            m->postSceneColor.width != depthTarget.width ||
            m->postSceneColor.height != depthTarget.height)
            return NO;

        BOOL msaa = m->msaaSamples > 1;
        BOOL bloom = seg->target == Q2M_TGT_SCENE_BLOOM;
        if (msaa && (!m->postMsaaScene || (bloom && !m->postMsaaBloom)))
            return NO;
        q2m_set_color_target(rpd.colorAttachments[0], m->postSceneColor, msaa ? m->postMsaaScene : nil);
        q2m_clear_color(rpd.colorAttachments[0], cc);
        if (bloom) {
            q2m_set_color_target(rpd.colorAttachments[1], m->postBloomColor, msaa ? m->postMsaaBloom : nil);
            q2m_clear_color(rpd.colorAttachments[1], MTLClearColorMake(0.0, 0.0, 0.0, 1.0));
        }
        q2m_clear_depth_stencil(rpd, depthTarget);
        if (seg->has_occlusion_queries && m->visBuf[slot]) {
            rpd.visibilityResultBuffer = m->visBuf[slot];
            *outHasVis = YES;
        }
        *outW = (uint32_t)m->postSceneColor.width;
        *outH = (uint32_t)m->postSceneColor.height;
        *outHasDepth = YES;
        return YES;
    }
    case Q2M_TGT_QUARTER_0:
    case Q2M_TGT_QUARTER_1: {
        id<MTLTexture> qtex = m->postQuarter[seg->target == Q2M_TGT_QUARTER_1 ? 1 : 0];
        if (!qtex)
            return NO;
        rpd.colorAttachments[0].texture = qtex;
        rpd.colorAttachments[0].loadAction = MTLLoadActionDontCare;
        rpd.colorAttachments[0].storeAction = MTLStoreActionStore;
        *outW = (uint32_t)qtex.width;
        *outH = (uint32_t)qtex.height;
        *outHasDepth = NO;
        return YES;
    }
    default:
        return NO;
    }
}

static void q2m_encode_empty_clear(Q2mRuntime *m, id<MTLCommandBuffer> cb, uint32_t slot,
                                   BOOL applyInplaceGamma, Q2mEncodeStats *stats)
{
    id<MTLTexture> colorTarget = m->frameColor[slot];
    if (!colorTarget || !m->depthTex)
        return;

    MTLRenderPassDescriptor *rpd = [MTLRenderPassDescriptor renderPassDescriptor];
    q2m_set_color_target(rpd.colorAttachments[0], colorTarget, m->msaaSamples > 1 ? m->msaaColor : nil);
    q2m_clear_color(rpd.colorAttachments[0], MTLClearColorMake(0.0, 0.0, 0.0, 1.0));
    q2m_clear_depth_stencil(rpd, m->depthTex);

    id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rpd];
    if (enc) {
        enc.label = @"q2m.pass.empty";
        if (applyInplaceGamma && q2m_encode_inplace_tile_gamma(m, enc, m->width, m->height))
            stats->tileGammaApplied = YES;
        [enc endEncoding];
        stats->encoders++;
        stats->renderEncoders++;
    } else {
        atomic_store(&m->hadError, true);
    }
}

void q2m_encode_frame(Q2mRuntime *m, id<MTLCommandBuffer> cb, uint32_t slot,
                      id<MTLBuffer> ringBuf, const q2m_frame_t *frame, Q2mEncodeStats *outStats)
{
    memset(outStats, 0, sizeof(*outStats));
    m->slotPresentTex[slot] = m->frameColor[slot];

    BOOL needGamma = !m->gammaIdentity;
    BOOL useInplaceGamma = (needGamma && m->inplaceGammaEnabled && m->msaaSamples == 1 && !m->msaaColor) ? YES : NO;
    BOOL useFallbackGamma = (needGamma && !useInplaceGamma) ? YES : NO;

    if (!frame || frame->num_segments == 0) {
        q2m_encode_empty_clear(m, cb, slot, useInplaceGamma, outStats);
        if (useFallbackGamma)
            q2m_encode_fallback_gamma(m, cb, slot, outStats);
        return;
    }

    q2m_res_query_t rq;
    q2m_validate_result_t vr;
    q2m_resource_make_query(m, &rq);
    q2m_cmd_validate_frame(frame, &rq, &vr);
    outStats->draws = vr.draws;
    outStats->shadowDraws = vr.shadow_draws;
    outStats->tris = vr.tris;
    outStats->uploads = vr.uploads;
    outStats->lightmapUpdates = vr.lightmap_updates;
    outStats->uploadAfterUse = vr.upload_after_use;
    outStats->uploadAfterUseLm = vr.upload_after_use_lm;
    outStats->uploadAfterUseOther = vr.upload_after_use_other;
    outStats->invalid = vr.invalid;
    outStats->bloomPasses = vr.bloom_passes;
    outStats->warpDraws = vr.warp_draws;
    outStats->segments = frame->num_segments;
    if (vr.invalid > 0)
        atomic_store(&m->hadError, true);

    NSMutableArray *resolvedPsos = nil;
    if (frame->num_pso_keys > 0) {
        resolvedPsos = [NSMutableArray arrayWithCapacity:frame->num_pso_keys];
        for (uint32_t k = 0; k < frame->num_pso_keys; k++) {
            id<MTLRenderPipelineState> pso = q2m_pipeline_get_pso(m, frame->pso_keys[k], YES);
            [resolvedPsos addObject:(pso ? (id)pso : (id)[NSNull null])];
        }
    }

    uint32_t lastFrameSeg = 0;
    uint32_t activeFrameSegs = 0;
    for (uint32_t s = 0; s < frame->num_segments; s++) {
        if (frame->segments[s].target == Q2M_TGT_FRAME) {
            lastFrameSeg = s;
            if (q2m_segment_has_draws(frame->cmds, &frame->segments[s]))
                activeFrameSegs++;
        }
    }
    if (!q2m_segment_has_draws(frame->cmds, &frame->segments[lastFrameSeg]))
        activeFrameSegs++;

    id<MTLTexture> frameMsaaTex = m->msaaColor;
    if (activeFrameSegs > 1u && m->msaaSamples > 1 && frameMsaaTex &&
        frameMsaaTex.storageMode == MTLStorageModeMemoryless)
        frameMsaaTex = q2m_ensure_msaa_private(m);

    BOOL frameTouched = NO;
    BOOL pendingFrameClear = NO;
    float pendingFrameClearRgba[4] = { 0.0f, 0.0f, 0.0f, 1.0f };

    for (uint32_t s = 0; s < frame->num_segments; s++) {
        const q2m_segment_t *seg = &frame->segments[s];

        if (seg->num_uploads > 0 && ringBuf) {
            id<MTLBlitCommandEncoder> blit = [cb blitCommandEncoder];
            if (blit) {
                blit.label = @"q2m.blit.hoisted";
                for (uint32_t ui = 0; ui < seg->num_uploads; ui++) {
                    const q2m_upload_t *u = &frame->uploads[seg->first_upload + ui];
                    if (u->tex_id == 0 || u->tex_id >= Q2M_MAX_TEXTURES)
                        continue;
                    id<MTLTexture> dstTex = m->texObjs[u->tex_id];
                    if (!dstTex)
                        continue;
                    if ((NSUInteger)u->ring_off > ringBuf.length ||
                        (NSUInteger)u->data_bytes > ringBuf.length - (NSUInteger)u->ring_off)
                        continue;
                    if ((NSUInteger)u->x + (NSUInteger)u->w > dstTex.width ||
                        (NSUInteger)u->y + (NSUInteger)u->h > dstTex.height)
                        continue;
                    [blit copyFromBuffer:ringBuf
                            sourceOffset:(NSUInteger)u->ring_off
                       sourceBytesPerRow:(NSUInteger)u->row_bytes
                     sourceBytesPerImage:(NSUInteger)u->data_bytes
                              sourceSize:MTLSizeMake((NSUInteger)u->w, (NSUInteger)u->h, 1)
                               toTexture:dstTex
                        destinationSlice:0
                        destinationLevel:0
                       destinationOrigin:MTLOriginMake((NSUInteger)u->x, (NSUInteger)u->y, 0)];
                }
                [blit endEncoding];
                outStats->encoders++;
            } else {
                atomic_store(&m->hadError, true);
            }
        }

        BOOL hasLaterFrameSeg = seg->target == Q2M_TGT_FRAME && s < lastFrameSeg;
        if (hasLaterFrameSeg && !q2m_segment_has_draws(frame->cmds, seg)) {
            if (seg->clear_color) {
                pendingFrameClear = YES;
                memcpy(pendingFrameClearRgba, seg->clear_rgba, sizeof(pendingFrameClearRgba));
            }
            continue;
        }

        MTLRenderPassDescriptor *rpd = [MTLRenderPassDescriptor renderPassDescriptor];
        uint32_t tgtW = 0, tgtH = 0;
        BOOL hasDepth = NO;
        BOOL segHasVis = NO;
        if (!q2m_configure_render_pass(m, slot, seg, frameTouched, hasLaterFrameSeg,
                                       seg->target == Q2M_TGT_FRAME ? pendingFrameClear : NO,
                                       pendingFrameClearRgba, frameMsaaTex,
                                       rpd, &tgtW, &tgtH, &hasDepth, &segHasVis))
            continue;
        if (seg->target == Q2M_TGT_FRAME)
            pendingFrameClear = NO;

        id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rpd];
        if (!enc) {
            atomic_store(&m->hadError, true);
            continue;
        }
        enc.label = (seg->target == Q2M_TGT_FRAME) ? @"q2m.pass.frame" : @"q2m.pass.seg";
        outStats->encoders++;
        outStats->renderEncoders++;

        int32_t vpX = 0, vpY = 0, vpW = (int32_t)tgtW, vpH = (int32_t)tgtH;
        uint8_t curDepthRange = Q2M_DEPTH_RANGE_FULL;
        BOOL vpDirty = NO;
        MTLViewport initVp = { 0.0, 0.0, (double)tgtW, (double)tgtH, 0.0, 1.0 };
        MTLScissorRect fullScissor = { 0, 0, (NSUInteger)tgtW, (NSUInteger)tgtH };
        MTLScissorRect curScissor = fullScissor;
        BOOL scissorEmpty = NO;
        [enc setViewport:initVp];
        [enc setScissorRect:fullScissor];

        __unsafe_unretained id<MTLRenderPipelineState> boundPso = nil;
        __unsafe_unretained id<MTLDepthStencilState> boundDss = nil;
        MTLCullMode boundCull = (MTLCullMode)0xff;
        MTLWinding boundWinding = (MTLWinding)0xff;
        MTLTriangleFillMode boundFill = (MTLTriangleFillMode)0xff;
        int boundDepthBias = -1;

        Q2mBoundBuffer boundVtx[3] = { { nil, ~0u }, { nil, ~0u }, { nil, ~0u } };
        Q2mBoundBuffer boundMd5[3] = { { nil, ~0u }, { nil, ~0u }, { nil, ~0u } };
        Q2mBoundBuffer boundVtxUbo = { nil, ~0u };
        Q2mBoundBuffer boundFragUbo = { nil, ~0u };
        Q2mBoundBuffer boundBlur = { nil, ~0u };
        __unsafe_unretained id<MTLTexture> boundTex[4] = { nil, nil, nil, nil };
        __unsafe_unretained id<MTLSamplerState> boundSmp[4] = { nil, nil, nil, nil };
        BOOL visActive = NO;

        for (uint32_t ci = 0; ci < seg->num_cmds; ci++) {
            uint32_t gidx = seg->first_cmd + ci;
            const q2m_cmd_t *cmd = &frame->cmds[gidx];

            if (cmd->op == Q2M_CMD_VIEWPORT) {
                vpX = cmd->u.rect.x;
                vpY = cmd->u.rect.y;
                vpW = cmd->u.rect.w > 0 ? cmd->u.rect.w : 1;
                vpH = cmd->u.rect.h > 0 ? cmd->u.rect.h : 1;
                vpDirty = YES;
                continue;
            }

            if (cmd->op == Q2M_CMD_SCISSOR) {
                MTLScissorRect sr;
                if (cmd->u.rect.enable) {
                    sr = q2m_clamp_scissor(cmd->u.rect.x, cmd->u.rect.y,
                                           cmd->u.rect.w, cmd->u.rect.h,
                                           tgtW, tgtH, &scissorEmpty);
                } else {
                    sr = fullScissor;
                    scissorEmpty = NO;
                }
                if (!scissorEmpty &&
                    (sr.x != curScissor.x || sr.y != curScissor.y ||
                     sr.width != curScissor.width || sr.height != curScissor.height)) {
                    [enc setScissorRect:sr];
                    curScissor = sr;
                }
                continue;
            }

            if (cmd->op == Q2M_CMD_OCCLUSION_BEGIN) {
                uint32_t qslot = cmd->u.query.slot;
                if (segHasVis && qslot < Q2M_MAX_FLARE_QUERIES) {
                    [enc setVisibilityResultMode:MTLVisibilityResultModeBoolean
                                          offset:(NSUInteger)qslot * sizeof(uint64_t)];
                    visActive = YES;
                    outStats->visMask.words[qslot >> 6] |= (1ull << (qslot & 63u));
                    outStats->visMask.any = YES;
                }
                continue;
            }

            if (cmd->op == Q2M_CMD_OCCLUSION_END) {
                if (visActive) {
                    [enc setVisibilityResultMode:MTLVisibilityResultModeDisabled offset:0];
                    visActive = NO;
                }
                continue;
            }

            if (scissorEmpty)
                continue;

            if (cmd->op == Q2M_CMD_CLEAR_QUAD) {
                if (cmd->pso_idx >= frame->num_pso_keys || !resolvedPsos)
                    continue;
                id obj = resolvedPsos[cmd->pso_idx];
                if (obj == [NSNull null])
                    continue;
                id<MTLRenderPipelineState> pso = obj;

                if (vpDirty || curDepthRange != Q2M_DEPTH_RANGE_FULL) {
                    MTLViewport vp = { (double)vpX, (double)vpY, (double)vpW, (double)vpH, 0.0, 1.0 };
                    [enc setViewport:vp];
                    vpDirty = NO;
                    curDepthRange = Q2M_DEPTH_RANGE_FULL;
                }
                if (boundPso != pso) {
                    [enc setRenderPipelineState:pso];
                    boundPso = pso;
                }
                if (hasDepth) {
                    BOOL clrD = (cmd->prim & Q2M_CLEAR_DEPTH) != 0;
                    BOOL clrS = (cmd->prim & Q2M_CLEAR_STENCIL) != 0;
                    id<MTLDepthStencilState> dss = q2m_pipeline_get_clear_dss(m, clrD, clrS);
                    if (dss && boundDss != dss) {
                        [enc setDepthStencilState:dss];
                        boundDss = dss;
                    }
                }
                if (boundCull != MTLCullModeNone) {
                    [enc setCullMode:MTLCullModeNone];
                    boundCull = MTLCullModeNone;
                }
                if (boundFill != MTLTriangleFillModeFill) {
                    [enc setTriangleFillMode:MTLTriangleFillModeFill];
                    boundFill = MTLTriangleFillModeFill;
                }
                if (boundDepthBias != 0) {
                    [enc setDepthBias:0.0f slopeScale:0.0f clamp:0.0f];
                    boundDepthBias = 0;
                }
                if (cmd->prim & Q2M_CLEAR_COLOR)
                    [enc setFragmentBytes:cmd->u.clear.rgba length:sizeof(cmd->u.clear.rgba) atIndex:6];
                [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
                continue;
            }

            if (cmd->op != Q2M_CMD_DRAW_INDEXED && cmd->op != Q2M_CMD_DRAW_ARRAYS)
                continue;
            if (cmd->count == 0 || cmd->pso_idx >= frame->num_pso_keys || !resolvedPsos)
                continue;

            id psoObj = resolvedPsos[cmd->pso_idx];
            if (psoObj == [NSNull null])
                continue;
            id<MTLRenderPipelineState> pso = psoObj;
            q2m_pso_key_t key = frame->pso_keys[cmd->pso_idx];

            uint32_t streamCount = q2m_layout_stream_count((q2m_layout_t)key.layout);
            __unsafe_unretained id<MTLBuffer> useVtxBuf[3] = { nil, nil, nil };
            uint32_t useVtxOff[3] = { 0, 0, 0 };
            BOOL streamsOk = YES;
            for (uint32_t sl = 0; sl < streamCount; sl++) {
                id<MTLBuffer> vb = nil;
                if (cmd->stream_flags & Q2M_STREAM_STATIC(sl)) {
                    uint32_t bid = cmd->u.draw.stream_id[sl];
                    if (bid > 0 && bid < Q2M_MAX_BUFFERS)
                        vb = m->bufObjs[bid];
                } else {
                    vb = ringBuf;
                }
                uint32_t voff = cmd->u.draw.stream_off[sl];
                if (!vb || (NSUInteger)voff >= vb.length) {
                    streamsOk = NO;
                    break;
                }
                useVtxBuf[sl] = vb;
                useVtxOff[sl] = voff;
            }
            if (!streamsOk)
                continue;

            id<MTLBuffer> idxBuf = nil;
            if (cmd->op == Q2M_CMD_DRAW_INDEXED) {
                if (cmd->stream_flags & Q2M_INDEX_STATIC) {
                    uint32_t bid = cmd->u.draw.index_id;
                    if (bid > 0 && bid < Q2M_MAX_BUFFERS)
                        idxBuf = m->bufObjs[bid];
                } else {
                    idxBuf = ringBuf;
                }
                size_t esz = (cmd->index_type == Q2M_INDEX_U16) ? sizeof(uint16_t) : sizeof(uint32_t);
                size_t ibytes = (size_t)cmd->count * esz;
                if (!idxBuf || (NSUInteger)cmd->u.draw.index_off > idxBuf.length ||
                    ibytes > idxBuf.length - (NSUInteger)cmd->u.draw.index_off)
                    continue;
            }

            if (key.vs != Q2M_VS_FULLSCREEN) {
                if (!ringBuf || cmd->uniform_off == Q2M_UNIFORM_NONE ||
                    (NSUInteger)cmd->uniform_off > ringBuf.length ||
                    Q2M_UNIFORM_BLOCK_BYTES > ringBuf.length - (NSUInteger)cmd->uniform_off)
                    continue;
            }

            __unsafe_unretained id<MTLBuffer> useMd5Buf[3] = { nil, nil, nil };
            uint32_t useMd5Off[3] = { 0u, 0u, 0u };
            if (key.vs == Q2M_VS_MD5) {
                if ((cmd->stream_flags & Q2M_STREAM_STATIC(2)) || !ringBuf || !frame->ring ||
                    !frame->cmd_md5 || !useVtxBuf[1])
                    continue;
                uint32_t jbytes = frame->cmd_md5[gidx].joint_bytes;
                uint32_t joff = cmd->u.draw.stream_off[2];
                if (jbytes < 64u || (jbytes % 64u) != 0u ||
                    (NSUInteger)joff > ringBuf.length ||
                    (NSUInteger)jbytes > ringBuf.length - (NSUInteger)joff)
                    continue;
                if (cmd->uniform_off > frame->ring_used ||
                    Q2M_UNIFORM_BLOCK_BYTES > frame->ring_used - cmd->uniform_off)
                    continue;
                uint32_t wOfs = 0u, jnOfs = 0u;
                memcpy(&wOfs, frame->ring + cmd->uniform_off + Q2M_UBO_WEIGHT_OFS, sizeof(wOfs));
                memcpy(&jnOfs, frame->ring + cmd->uniform_off + Q2M_UBO_JOINTNUM_OFS, sizeof(jnOfs));
                uint32_t count = frame->cmd_md5[gidx].num_weights;
                if (!q2m_md5_weights_fit(useVtxBuf[1].length, wOfs, count) ||
                    !q2m_md5_jointnums_fit(useVtxBuf[1].length, jnOfs, count))
                    continue;
                useMd5Buf[0] = ringBuf;
                useMd5Off[0] = joff;
                useMd5Buf[1] = useVtxBuf[1];
                useMd5Off[1] = wOfs;
                useMd5Buf[2] = useVtxBuf[1];
                useMd5Off[2] = jnOfs;
            }

            uint32_t texMask = 0u;
            id<MTLTexture> useTex[4] = { nil, nil, nil, nil };
            id<MTLSamplerState> useSmp[4] = { nil, nil, nil, nil };
            if (key.fs == Q2M_FS_MAIN) {
                if (key.fc & Q2M_FC_BIT(Q2M_FC_DEFAULT_SKY))
                    texMask |= (1u << 3);
                else
                    texMask |= (1u << 0);
                if (key.fc & (Q2M_FC_BIT(Q2M_FC_LIGHTMAP) | Q2M_FC_BIT(Q2M_FC_CLASSIC_SKY) | Q2M_FC_BIT(Q2M_FC_BLOOM_OUT)))
                    texMask |= (1u << 1);
                if (key.fc & Q2M_FC_BIT(Q2M_FC_GLOWMAP))
                    texMask |= (1u << 2);

                BOOL texOk = YES;
                for (uint32_t t = 0; t < 4u; t++) {
                    if (!(texMask & (1u << t)))
                        continue;
                    id<MTLTexture> tex = nil;
                    id<MTLSamplerState> smp = nil;
                    if (!q2m_resource_get_tex_and_sampler(m, cmd->u.draw.tex[t], &tex, &smp)) {
                        texOk = NO;
                        break;
                    }
                    useTex[t] = tex;
                    useSmp[t] = smp;
                }
                if (!texOk)
                    continue;
                if ((key.fc & Q2M_FC_BIT(Q2M_FC_BLUR_GAUSS)) &&
                    (!ringBuf || seg->blur_ring_off == Q2M_UNIFORM_NONE ||
                     (NSUInteger)seg->blur_ring_off > ringBuf.length ||
                     sizeof(q2m_blur_table_t) > ringBuf.length - (NSUInteger)seg->blur_ring_off))
                    continue;
            }

            if (boundPso != pso) {
                [enc setRenderPipelineState:pso];
                boundPso = pso;
            }

            if (hasDepth) {
                id<MTLDepthStencilState> dss = q2m_pipeline_get_dss(m, (q2m_dss_t)cmd->dss);
                if (dss && boundDss != dss) {
                    [enc setDepthStencilState:dss];
                    boundDss = dss;
                }
            }

            uint8_t rcull = Q2M_RASTER_CULL(cmd->raster);
            MTLCullMode cull = (rcull == Q2M_CULL_NONE) ? MTLCullModeNone
                               : (rcull == Q2M_CULL_FRONT) ? MTLCullModeFront : MTLCullModeBack;
            if (boundCull != cull) {
                [enc setCullMode:cull];
                boundCull = cull;
            }

            MTLWinding winding = Q2M_RASTER_CCW(cmd->raster) ? MTLWindingCounterClockwise : MTLWindingClockwise;
            if (boundWinding != winding) {
                [enc setFrontFacingWinding:winding];
                boundWinding = winding;
            }

            MTLTriangleFillMode fill = Q2M_RASTER_LINES(cmd->raster) ? MTLTriangleFillModeLines : MTLTriangleFillModeFill;
            if (boundFill != fill) {
                [enc setTriangleFillMode:fill];
                boundFill = fill;
            }

            int wantBias = Q2M_RASTER_DEPTH_BIAS(cmd->raster) ? 1 : 0;
            if (boundDepthBias != wantBias) {
                [enc setDepthBias:(wantBias ? -2.0f : 0.0f)
                       slopeScale:(wantBias ? -1.0f : 0.0f)
                            clamp:0.0f];
                boundDepthBias = wantBias;
            }

            uint8_t drange = Q2M_RASTER_DEPTH_RANGE(cmd->raster);
            if (vpDirty || drange != curDepthRange) {
                double znear = 0.0, zfar = 1.0;
                q2m_depth_range_bounds(drange, &znear, &zfar);
                MTLViewport vp = { (double)vpX, (double)vpY, (double)vpW, (double)vpH, znear, zfar };
                [enc setViewport:vp];
                vpDirty = NO;
                curDepthRange = drange;
            }

            if (key.vs != Q2M_VS_FULLSCREEN)
                q2m_bind_vertex_buffer(enc, &boundVtxUbo, ringBuf, cmd->uniform_off, 4);

            if (key.fs == Q2M_FS_MAIN) {
                q2m_bind_fragment_buffer(enc, &boundFragUbo, ringBuf, cmd->uniform_off, 4);
                if (key.fc & Q2M_FC_BIT(Q2M_FC_BLUR_GAUSS))
                    q2m_bind_fragment_buffer(enc, &boundBlur, ringBuf, seg->blur_ring_off, 5);

                for (uint32_t t = 0; t < 4u; t++) {
                    if (!(texMask & (1u << t)))
                        continue;
                    if (boundTex[t] != useTex[t]) {
                        [enc setFragmentTexture:useTex[t] atIndex:t];
                        boundTex[t] = useTex[t];
                    }
                    if (boundSmp[t] != useSmp[t]) {
                        [enc setFragmentSamplerState:useSmp[t] atIndex:t];
                        boundSmp[t] = useSmp[t];
                    }
                }
            }

            for (uint32_t sl = 0; sl < streamCount; sl++)
                q2m_bind_vertex_buffer(enc, &boundVtx[sl], useVtxBuf[sl], useVtxOff[sl], sl);

            if (key.vs == Q2M_VS_MD5) {
                for (uint32_t mi = 0; mi < 3u; mi++)
                    q2m_bind_vertex_buffer(enc, &boundMd5[mi], useMd5Buf[mi], useMd5Off[mi], 5u + mi);
            }

            MTLPrimitiveType ptype = q2m_mtl_prim(cmd->prim);
            if (cmd->op == Q2M_CMD_DRAW_ARRAYS) {
                [enc drawPrimitives:ptype
                        vertexStart:(NSUInteger)frame->cmd_first_vert[gidx]
                        vertexCount:(NSUInteger)cmd->count];
            } else {
                MTLIndexType itype = (cmd->index_type == Q2M_INDEX_U16) ? MTLIndexTypeUInt16 : MTLIndexTypeUInt32;
                [enc drawIndexedPrimitives:ptype
                                indexCount:(NSUInteger)cmd->count
                                 indexType:itype
                               indexBuffer:idxBuf
                         indexBufferOffset:(NSUInteger)cmd->u.draw.index_off];
            }
        }

        if (visActive) {
            [enc setVisibilityResultMode:MTLVisibilityResultModeDisabled offset:0];
            visActive = NO;
        }
        if (seg->target == Q2M_TGT_FRAME && !hasLaterFrameSeg && useInplaceGamma) {
            if (q2m_encode_inplace_tile_gamma(m, enc, tgtW, tgtH))
                outStats->tileGammaApplied = YES;
        }
        [enc endEncoding];
        if (seg->target == Q2M_TGT_FRAME)
            frameTouched = YES;
    }

    if (!frameTouched)
        q2m_encode_empty_clear(m, cb, slot, useInplaceGamma, outStats);
    if (useFallbackGamma)
        q2m_encode_fallback_gamma(m, cb, slot, outStats);
}
