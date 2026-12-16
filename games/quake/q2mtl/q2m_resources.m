/*
Copyright (C) 2026 QL on Mac contributors

This program is free software; you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation; either version 2 of the License, or
(at your option) any later version.
*/

#include "q2m_local.h"

static int q2m_max_mip_levels(int w, int h)
{
    int dim = w > h ? w : h;
    int levels = 1;
    while (dim > 1) {
        dim >>= 1;
        levels++;
    }
    return levels;
}

static BOOL q2m_blit_upload_immediate(Q2mRuntime *m, id<MTLTexture> tex, int level,
                                      int x, int y, int w, int h, int row_bytes, const void *rgba)
{
    if (!m || !m->device || !m->queue || !tex || !rgba || w <= 0 || h <= 0)
        return NO;

    @autoreleasepool {
        size_t packedRow = (size_t)w * 4u;
        size_t totalBytes = packedRow * (size_t)h;
        if ((size_t)row_bytes < packedRow)
            return NO;

        id<MTLBuffer> staging = [m->device newBufferWithLength:totalBytes
                                                       options:MTLResourceStorageModeShared];
        if (!staging)
            return NO;

        const uint8_t *src = (const uint8_t *)rgba;
        uint8_t *dst = (uint8_t *)staging.contents;
        if ((size_t)row_bytes == packedRow) {
            memcpy(dst, src, totalBytes);
        } else {
            for (int row = 0; row < h; row++)
                memcpy(dst + (size_t)row * packedRow, src + (size_t)row * (size_t)row_bytes, packedRow);
        }

        id<MTLCommandBuffer> cb = [m->queue commandBuffer];
        if (!cb)
            return NO;
        cb.label = @"q2m.texUpload";

        id<MTLBlitCommandEncoder> blit = [cb blitCommandEncoder];
        if (!blit)
            return NO;
        [blit copyFromBuffer:staging
                sourceOffset:0
           sourceBytesPerRow:packedRow
         sourceBytesPerImage:totalBytes
                  sourceSize:MTLSizeMake((NSUInteger)w, (NSUInteger)h, 1)
                   toTexture:tex
            destinationSlice:0
            destinationLevel:(NSUInteger)level
           destinationOrigin:MTLOriginMake((NSUInteger)x, (NSUInteger)y, 0)];
        [blit endEncoding];

        m->lastUploadCB = cb;
        [cb commit];
        return YES;
    }
}

void q2m_resources_init(Q2mRuntime *m)
{
    if (!m || !m->device)
        return;

    memset(m->texMeta, 0, sizeof(m->texMeta));
    memset(m->bufMeta, 0, sizeof(m->bufMeta));
    for (uint32_t i = 0; i < Q2M_FRAME_SLOTS; i++) {
        m->frameRing[i] = [m->device newBufferWithLength:Q2M_RING_INIT_BYTES
                                                options:MTLResourceStorageModeShared];
        if (m->frameRing[i]) {
            m->frameRing[i].label = [NSString stringWithFormat:@"q2m.ring[%u]", i];
            m->frameRingSize[i] = Q2M_RING_INIT_BYTES;
        } else {
            m->frameRingSize[i] = 0;
            atomic_store(&m->hadError, true);
        }
        NSUInteger visBytes = (NSUInteger)Q2M_MAX_FLARE_QUERIES * sizeof(uint64_t);
        m->visBuf[i] = [m->device newBufferWithLength:visBytes
                                              options:MTLResourceStorageModeShared];
        if (m->visBuf[i]) {
            m->visBuf[i].label = [NSString stringWithFormat:@"q2m.vis[%u]", i];
            memset(m->visBuf[i].contents, 0, visBytes);
        } else {
            atomic_store(&m->hadError, true);
        }
    }
}

void q2m_resources_shutdown(Q2mRuntime *m)
{
    if (!m)
        return;

    for (uint32_t i = 0; i < Q2M_MAX_TEXTURES; i++) {
        if (m->texObjs[i]) {
            q2m_defer_release(m, m->texObjs[i]);
            m->texObjs[i] = nil;
        }
        m->texSamplers[i] = nil;
        memset(&m->texMeta[i], 0, sizeof(m->texMeta[i]));
    }
    for (uint32_t i = 0; i < Q2M_MAX_BUFFERS; i++) {
        if (m->bufObjs[i]) {
            q2m_defer_release(m, m->bufObjs[i]);
            m->bufObjs[i] = nil;
        }
        memset(&m->bufMeta[i], 0, sizeof(m->bufMeta[i]));
    }
    for (uint32_t i = 0; i < Q2M_FRAME_SLOTS; i++) {
        if (m->frameRing[i]) {
            q2m_defer_release(m, m->frameRing[i]);
            m->frameRing[i] = nil;
            m->frameRingSize[i] = 0;
        }
        if (m->visBuf[i]) {
            q2m_defer_release(m, m->visBuf[i]);
            m->visBuf[i] = nil;
        }
    }
    if (m->postSceneColor) {
        q2m_defer_release(m, m->postSceneColor);
        m->postSceneColor = nil;
    }
    if (m->postBloomColor) {
        q2m_defer_release(m, m->postBloomColor);
        m->postBloomColor = nil;
    }
    for (int i = 0; i < 2; i++) {
        if (m->postQuarter[i]) {
            q2m_defer_release(m, m->postQuarter[i]);
            m->postQuarter[i] = nil;
        }
    }
    if (m->postMsaaScene) {
        q2m_defer_release(m, m->postMsaaScene);
        m->postMsaaScene = nil;
    }
    if (m->postMsaaBloom) {
        q2m_defer_release(m, m->postMsaaBloom);
        m->postMsaaBloom = nil;
    }
    if (m->postDepthTex) {
        q2m_defer_release(m, m->postDepthTex);
        m->postDepthTex = nil;
    }
    memset(m->postTexBound, 0, sizeof(m->postTexBound));
    memset(m->postTexIds, 0, sizeof(m->postTexIds));
}

void q2m_defer_release(Q2mRuntime *m, id obj)
{
    if (!m || !obj)
        return;

    Q2mDeferredItem *item = [Q2mDeferredItem new];
    item->retireSerial = m->frameSerial + 1u;
    item->object = obj;

    os_unfair_lock_lock(&m->deferredLock);
    [m->deferred addObject:item];
    os_unfair_lock_unlock(&m->deferredLock);
}

void q2m_drain_deferred(Q2mRuntime *m, uint64_t upToSerial)
{
    if (!m)
        return;

    @autoreleasepool {
        NSMutableArray<Q2mDeferredItem *> *releaseList = nil;

        os_unfair_lock_lock(&m->deferredLock);
        if (m->deferred.count > 0) {
            if (upToSerial == UINT64_MAX) {
                releaseList = [m->deferred copy];
                [m->deferred removeAllObjects];
            } else {
                NSMutableIndexSet *drop = [NSMutableIndexSet indexSet];
                releaseList = [NSMutableArray array];
                [m->deferred enumerateObjectsUsingBlock:^(Q2mDeferredItem *item, NSUInteger idx, BOOL *stop) {
                    (void)stop;
                    if (item->retireSerial <= upToSerial) {
                        [drop addIndex:idx];
                        [releaseList addObject:item];
                    }
                }];
                if (drop.count > 0)
                    [m->deferred removeObjectsAtIndexes:drop];
            }
        }
        os_unfair_lock_unlock(&m->deferredLock);

        releaseList = nil;
    }
}

id<MTLBuffer> q2m_ring_ensure(Q2mRuntime *m, uint32_t slot, uint32_t requiredBytes)
{
    if (!m || !m->device || slot >= Q2M_FRAME_SLOTS || requiredBytes > Q2M_RING_MAX_BYTES)
        return nil;

    if (m->frameRing[slot] && m->frameRingSize[slot] >= requiredBytes)
        return m->frameRing[slot];

    uint32_t nextSize = m->frameRingSize[slot] ? m->frameRingSize[slot] : Q2M_RING_INIT_BYTES;
    while (nextSize < requiredBytes && nextSize < Q2M_RING_MAX_BYTES)
        nextSize *= 2u;
    if (nextSize > Q2M_RING_MAX_BYTES)
        nextSize = Q2M_RING_MAX_BYTES;
    if (nextSize < requiredBytes)
        return nil;

    id<MTLBuffer> grown = [m->device newBufferWithLength:(NSUInteger)nextSize
                                                 options:MTLResourceStorageModeShared];
    if (!grown)
        return nil;
    grown.label = [NSString stringWithFormat:@"q2m.ring[%u]", slot];

    if (m->frameRing[slot])
        q2m_defer_release(m, m->frameRing[slot]);
    m->frameRing[slot] = grown;
    m->frameRingSize[slot] = nextSize;
    return grown;
}

BOOL q2m_resource_get_tex_and_sampler(Q2mRuntime *m, uint32_t tex_id,
                                      id<MTLTexture> __autoreleasing *outTex,
                                      id<MTLSamplerState> __autoreleasing *outSampler)
{
    if (!m || tex_id == 0 || tex_id >= Q2M_MAX_TEXTURES || !m->texMeta[tex_id].defined)
        return NO;

    id<MTLTexture> tex = m->texObjs[tex_id];
    if (!tex)
        return NO;

    id<MTLSamplerState> smp = m->texSamplers[tex_id];
    if (!smp) {
        smp = q2m_pipeline_get_sampler(m, m->texMeta[tex_id].sampler);
        m->texSamplers[tex_id] = smp;
    }
    if (!smp)
        return NO;

    if (outTex)
        *outTex = tex;
    if (outSampler)
        *outSampler = smp;
    return YES;
}

static bool q2m_metal_query_tex(void *ctx, uint32_t tex_id, q2m_tex_info_t *out)
{
    Q2mRuntime *m = (__bridge Q2mRuntime *)ctx;
    if (!m || tex_id == 0 || tex_id >= Q2M_MAX_TEXTURES || !m->texMeta[tex_id].allocated)
        return false;

    const Q2mTexMeta *t = &m->texMeta[tex_id];
    out->defined = t->defined;
    out->kind = t->kind;
    out->w = t->w;
    out->h = t->h;
    out->is_lightmap = t->isLightmap;
    return true;
}

static bool q2m_metal_query_buf(void *ctx, uint32_t buf_id, q2m_buf_info_t *out)
{
    Q2mRuntime *m = (__bridge Q2mRuntime *)ctx;
    if (!m || buf_id == 0 || buf_id >= Q2M_MAX_BUFFERS || !m->bufMeta[buf_id].allocated)
        return false;

    const Q2mBufMeta *b = &m->bufMeta[buf_id];
    out->allocated = b->allocated;
    out->kind = b->kind;
    out->size = b->size;
    out->data = m->bufObjs[buf_id] ? (const uint8_t *)m->bufObjs[buf_id].contents : NULL;
    return true;
}

void q2m_resource_make_query(Q2mRuntime *m, q2m_res_query_t *outQuery)
{
    outQuery->query_tex = q2m_metal_query_tex;
    outQuery->query_buf = q2m_metal_query_buf;
    outQuery->ctx = (__bridge void *)m;
}

uint32_t q2m_tex_alloc(void)
{
    Q2mRuntime *m = g_q2m;
    if (!m)
        return 0;

    for (uint32_t i = 1; i < Q2M_MAX_TEXTURES; i++) {
        if (!m->texMeta[i].allocated) {
            memset(&m->texMeta[i], 0, sizeof(m->texMeta[i]));
            m->texMeta[i].allocated = true;
            m->texObjs[i] = nil;
            m->texSamplers[i] = nil;
            return i;
        }
    }

    atomic_store(&m->hadError, true);
    return 0;
}

void q2m_tex_mark_lightmap(uint32_t tex_id)
{
    Q2mRuntime *m = g_q2m;
    if (!m || tex_id == 0 || tex_id >= Q2M_MAX_TEXTURES || !m->texMeta[tex_id].allocated)
        return;
    m->texMeta[tex_id].isLightmap = true;
}

void q2m_tex_define(uint32_t tex_id, q2m_tex_kind_t kind, int w, int h, int levels, q2m_sampler_t sampler)
{
    Q2mRuntime *m = g_q2m;
    if (!m || !m->device || tex_id == 0 || tex_id >= Q2M_MAX_TEXTURES || !m->texMeta[tex_id].allocated) {
        if (m) {
            m->invalidCount++;
            atomic_store(&m->hadError, true);
        }
        return;
    }
    if (w <= 0 || h <= 0 || levels <= 0 || levels > q2m_max_mip_levels(w, h)) {
        m->invalidCount++;
        atomic_store(&m->hadError, true);
        return;
    }

    Q2mTexMeta *t = &m->texMeta[tex_id];
    if (kind == Q2M_TEX_DYNAMIC && t->defined && t->kind == Q2M_TEX_DYNAMIC &&
        t->w == w && t->h == h && t->levels == levels && m->texObjs[tex_id]) {
        t->sampler = sampler;
        m->texSamplers[tex_id] = q2m_pipeline_get_sampler(m, sampler);
        return;
    }

    @autoreleasepool {
        if (m->texObjs[tex_id]) {
            q2m_defer_release(m, m->texObjs[tex_id]);
            m->texObjs[tex_id] = nil;
        }

        id<MTLTexture> tex = nil;
        if (kind == Q2M_TEX_STATIC || kind == Q2M_TEX_DYNAMIC) {
            MTLTextureDescriptor *desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
                                                                                            width:(NSUInteger)w
                                                                                           height:(NSUInteger)h
                                                                                        mipmapped:(levels > 1)];
            desc.mipmapLevelCount = (NSUInteger)levels;
            desc.usage = MTLTextureUsageShaderRead;
            if (kind == Q2M_TEX_STATIC) {
                desc.storageMode = MTLStorageModeShared;
                desc.hazardTrackingMode = MTLHazardTrackingModeUntracked;
            } else {
                desc.storageMode = MTLStorageModePrivate;
                desc.hazardTrackingMode = MTLHazardTrackingModeTracked;
            }
            tex = [m->device newTextureWithDescriptor:desc];
            if (!tex) {
                atomic_store(&m->hadError, true);
                return;
            }
            tex.label = [NSString stringWithFormat:(kind == Q2M_TEX_STATIC ? @"q2m.staticTex[%u]" : @"q2m.dynamicTex[%u]"), tex_id];
        } else if (kind == Q2M_TEX_CUBE) {
            if (w != h) {
                m->invalidCount++;
                atomic_store(&m->hadError, true);
                return;
            }
            MTLTextureDescriptor *desc = [MTLTextureDescriptor textureCubeDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
                                                                                               size:(NSUInteger)w
                                                                                          mipmapped:NO];
            desc.storageMode = MTLStorageModeShared;
            desc.hazardTrackingMode = MTLHazardTrackingModeUntracked;
            desc.usage = MTLTextureUsageShaderRead;
            tex = [m->device newTextureWithDescriptor:desc];
            if (!tex) {
                atomic_store(&m->hadError, true);
                return;
            }
            tex.label = [NSString stringWithFormat:@"q2m.cubeTex[%u]", tex_id];
        }

        m->texObjs[tex_id] = tex;
        m->texSamplers[tex_id] = q2m_pipeline_get_sampler(m, sampler);
        t->defined = true;
        t->kind = kind;
        t->w = w;
        t->h = h;
        t->levels = levels;
        t->sampler = sampler;
    }
}

void q2m_tex_upload_level(uint32_t tex_id, int level, const void *rgba, int w, int h)
{
    Q2mRuntime *m = g_q2m;
    if (!m || tex_id == 0 || tex_id >= Q2M_MAX_TEXTURES || !m->texMeta[tex_id].defined) {
        if (m) {
            m->invalidCount++;
            atomic_store(&m->hadError, true);
        }
        return;
    }
    Q2mTexMeta *t = &m->texMeta[tex_id];
    if (level < 0 || level >= t->levels || w <= 0 || h <= 0 || !rgba) {
        m->invalidCount++;
        atomic_store(&m->hadError, true);
        return;
    }
    int mipW = t->w >> level;
    int mipH = t->h >> level;
    if (mipW < 1)
        mipW = 1;
    if (mipH < 1)
        mipH = 1;
    if (w != mipW || h != mipH) {
        m->invalidCount++;
        atomic_store(&m->hadError, true);
        return;
    }

    id<MTLTexture> tex = m->texObjs[tex_id];
    if (!tex) {
        atomic_store(&m->hadError, true);
        return;
    }

    if (t->kind == Q2M_TEX_STATIC) {
        [tex replaceRegion:MTLRegionMake2D(0, 0, (NSUInteger)w, (NSUInteger)h)
               mipmapLevel:(NSUInteger)level
                 withBytes:rgba
               bytesPerRow:(NSUInteger)w * 4u];
    } else if (t->kind == Q2M_TEX_DYNAMIC) {
        if (q2m_cmd_in_frame() && level == 0) {
            if (!q2m_cmd_record_upload(tex_id, 0, 0, w, h, w * 4, rgba)) {
                m->invalidCount++;
                atomic_store(&m->hadError, true);
            }
        } else {
            if (!q2m_blit_upload_immediate(m, tex, level, 0, 0, w, h, w * 4, rgba))
                atomic_store(&m->hadError, true);
        }
    }
}

void q2m_tex_update(uint32_t tex_id, int x, int y, int w, int h, int row_bytes, const void *rgba)
{
    Q2mRuntime *m = g_q2m;
    if (!m || tex_id == 0 || tex_id >= Q2M_MAX_TEXTURES || !m->texMeta[tex_id].defined) {
        if (m) {
            m->invalidCount++;
            atomic_store(&m->hadError, true);
        }
        return;
    }
    Q2mTexMeta *t = &m->texMeta[tex_id];
    if (x < 0 || y < 0 || w <= 0 || h <= 0 || x + w > t->w || y + h > t->h || row_bytes < w * 4 || !rgba) {
        m->invalidCount++;
        atomic_store(&m->hadError, true);
        return;
    }

    if (q2m_cmd_in_frame()) {
        if (t->kind != Q2M_TEX_DYNAMIC) {
            m->invalidCount++;
            atomic_store(&m->hadError, true);
            q2m_logf(true, "q2m: invalid tex_update on non-dynamic tex=%u in frame\n", tex_id);
            return;
        }
        if (!q2m_cmd_record_upload(tex_id, x, y, w, h, row_bytes, rgba)) {
            m->invalidCount++;
            atomic_store(&m->hadError, true);
        }
        return;
    }

    id<MTLTexture> tex = m->texObjs[tex_id];
    if (!tex) {
        atomic_store(&m->hadError, true);
        return;
    }

    if (t->kind == Q2M_TEX_DYNAMIC) {
        if (!q2m_blit_upload_immediate(m, tex, 0, x, y, w, h, row_bytes, rgba)) {
            atomic_store(&m->hadError, true);
        } else {
            m->totalUploads++;
            if (t->isLightmap)
                m->totalLightmapUpdates++;
        }
    } else if (t->kind == Q2M_TEX_STATIC) {
        [tex replaceRegion:MTLRegionMake2D((NSUInteger)x, (NSUInteger)y, (NSUInteger)w, (NSUInteger)h)
               mipmapLevel:0
                 withBytes:rgba
               bytesPerRow:(NSUInteger)row_bytes];
    }
}

void q2m_tex_upload(uint32_t tex_id, q2m_tex_kind_t kind, int w, int h, const void *rgba)
{
    Q2mRuntime *m = g_q2m;
    if (!m || tex_id == 0 || tex_id >= Q2M_MAX_TEXTURES || !m->texMeta[tex_id].allocated) {
        if (m) {
            m->invalidCount++;
            atomic_store(&m->hadError, true);
        }
        return;
    }
    q2m_sampler_t s = m->texMeta[tex_id].defined ? m->texMeta[tex_id].sampler : Q2M_SAMPLER_LINEAR_CLAMP_NOMIP;
    q2m_tex_define(tex_id, kind, w, h, 1, s);
    if (rgba)
        q2m_tex_update(tex_id, 0, 0, w, h, w * 4, rgba);
}

void q2m_tex_cube_define(uint32_t tex_id, int size, const void *faces[6], q2m_sampler_t sampler)
{
    Q2mRuntime *m = g_q2m;
    if (!m || tex_id == 0 || tex_id >= Q2M_MAX_TEXTURES || !m->texMeta[tex_id].allocated || size <= 0 || !faces) {
        if (m) {
            m->invalidCount++;
            atomic_store(&m->hadError, true);
        }
        return;
    }
    for (int i = 0; i < 6; i++) {
        if (!faces[i]) {
            m->invalidCount++;
            atomic_store(&m->hadError, true);
            return;
        }
    }
    q2m_tex_define(tex_id, Q2M_TEX_CUBE, size, size, 1, sampler);
    id<MTLTexture> tex = m->texObjs[tex_id];
    if (!tex)
        return;

    NSUInteger rowBytes = (NSUInteger)size * 4u;
    NSUInteger sliceBytes = rowBytes * (NSUInteger)size;
    MTLRegion region = MTLRegionMake2D(0, 0, (NSUInteger)size, (NSUInteger)size);
    for (int i = 0; i < 6; i++) {
        [tex replaceRegion:region
               mipmapLevel:0
                     slice:(NSUInteger)i
                 withBytes:faces[i]
               bytesPerRow:rowBytes
             bytesPerImage:sliceBytes];
    }
}

static id<MTLTexture> q2m_post_tex_for_slot(Q2mRuntime *m, q2m_post_tex_t slot)
{
    switch (slot) {
    case Q2M_POST_SCENE:  return m->postSceneColor;
    case Q2M_POST_BLOOM:  return m->postBloomColor;
    case Q2M_POST_BLUR_0: return m->postQuarter[0];
    case Q2M_POST_BLUR_1: return m->postQuarter[1];
    }
    return nil;
}

static void q2m_apply_post_binding(Q2mRuntime *m, int slot)
{
    if (!m || slot < 0 || slot >= 4 || !m->postTexBound[slot])
        return;

    uint32_t texId = m->postTexIds[slot];
    if (texId == 0 || texId >= Q2M_MAX_TEXTURES || !m->texMeta[texId].allocated)
        return;

    id<MTLTexture> tex = q2m_post_tex_for_slot(m, (q2m_post_tex_t)slot);
    if (m->texObjs[texId] && m->texObjs[texId] != tex)
        q2m_defer_release(m, m->texObjs[texId]);

    Q2mTexMeta *t = &m->texMeta[texId];
    m->texObjs[texId] = tex;
    t->kind = Q2M_TEX_TARGET;
    t->sampler = m->postTexSamplers[slot];
    if (tex) {
        m->texSamplers[texId] = q2m_pipeline_get_sampler(m, t->sampler);
        t->defined = true;
        t->w = (int)tex.width;
        t->h = (int)tex.height;
        t->levels = 1;
    } else {
        m->texSamplers[texId] = nil;
        t->defined = false;
        t->w = 0;
        t->h = 0;
        t->levels = 0;
    }
}

void q2m_resources_refresh_post_bindings(Q2mRuntime *m)
{
    if (!m)
        return;
    for (int i = 0; i < 4; i++)
        q2m_apply_post_binding(m, i);
}

void q2m_tex_bind_post(uint32_t tex_id, q2m_post_tex_t slot, q2m_sampler_t sampler)
{
    Q2mRuntime *m = g_q2m;
    if (!m || (int)slot < 0 || (int)slot >= 4)
        return;
    if (tex_id == 0 || tex_id >= Q2M_MAX_TEXTURES || !m->texMeta[tex_id].allocated) {
        m->invalidCount++;
        atomic_store(&m->hadError, true);
        return;
    }

    m->postTexIds[slot] = tex_id;
    m->postTexSamplers[slot] = sampler;
    m->postTexBound[slot] = YES;
    q2m_apply_post_binding(m, (int)slot);
}

void q2m_tex_set_sampler(uint32_t tex_id, q2m_sampler_t sampler)
{
    Q2mRuntime *m = g_q2m;
    if (!m || tex_id == 0 || tex_id >= Q2M_MAX_TEXTURES || !m->texMeta[tex_id].allocated)
        return;
    m->texMeta[tex_id].sampler = sampler;
    m->texSamplers[tex_id] = q2m_pipeline_get_sampler(m, sampler);
}

void q2m_tex_free(uint32_t tex_id)
{
    Q2mRuntime *m = g_q2m;
    if (!m || tex_id == 0 || tex_id >= Q2M_MAX_TEXTURES)
        return;
    for (int i = 0; i < 4; i++) {
        if (m->postTexBound[i] && m->postTexIds[i] == tex_id) {
            m->postTexBound[i] = NO;
            m->postTexIds[i] = 0;
        }
    }
    if (m->texObjs[tex_id]) {
        q2m_defer_release(m, m->texObjs[tex_id]);
        m->texObjs[tex_id] = nil;
    }
    m->texSamplers[tex_id] = nil;
    memset(&m->texMeta[tex_id], 0, sizeof(m->texMeta[tex_id]));
}

uint32_t q2m_buffer_create(q2m_buf_kind_t kind, size_t size, const void *init)
{
    Q2mRuntime *m = g_q2m;
    if (!m || !m->device || size == 0)
        return 0;

    uint32_t buf_id = 0;
    for (uint32_t i = 1; i < Q2M_MAX_BUFFERS; i++) {
        if (!m->bufMeta[i].allocated) {
            buf_id = i;
            break;
        }
    }
    if (!buf_id) {
        atomic_store(&m->hadError, true);
        return 0;
    }

    MTLResourceOptions opts = MTLResourceStorageModeShared | MTLResourceHazardTrackingModeUntracked;
    id<MTLBuffer> buf = init
        ? [m->device newBufferWithBytes:init length:(NSUInteger)size options:opts]
        : [m->device newBufferWithLength:(NSUInteger)size options:opts];
    if (!buf) {
        atomic_store(&m->hadError, true);
        return 0;
    }
    buf.label = (kind == Q2M_BUF_STATIC_INDEX) ? @"q2m.staticIndex" : @"q2m.staticVertex";

    m->bufMeta[buf_id].allocated = true;
    m->bufMeta[buf_id].kind = kind;
    m->bufMeta[buf_id].size = size;
    m->bufObjs[buf_id] = buf;
    return buf_id;
}

void q2m_buffer_write(uint32_t buf_id, size_t off, const void *data, size_t len)
{
    Q2mRuntime *m = g_q2m;
    if (!m || buf_id == 0 || buf_id >= Q2M_MAX_BUFFERS || !m->bufMeta[buf_id].allocated || !m->bufObjs[buf_id]) {
        if (m) {
            m->invalidCount++;
            atomic_store(&m->hadError, true);
        }
        return;
    }
    if (off > m->bufMeta[buf_id].size || len > m->bufMeta[buf_id].size - off || (!data && len > 0)) {
        m->invalidCount++;
        atomic_store(&m->hadError, true);
        return;
    }
    if (len > 0)
        memcpy((uint8_t *)m->bufObjs[buf_id].contents + off, data, len);
}

void q2m_buffer_free(uint32_t buf_id)
{
    Q2mRuntime *m = g_q2m;
    if (!m || buf_id == 0 || buf_id >= Q2M_MAX_BUFFERS)
        return;
    if (m->bufObjs[buf_id]) {
        q2m_defer_release(m, m->bufObjs[buf_id]);
        m->bufObjs[buf_id] = nil;
    }
    memset(&m->bufMeta[buf_id], 0, sizeof(m->bufMeta[buf_id]));
}

int q2m_read_pixels(int x, int y, int w, int h, int bpp, bool bottom_up, void *out)
{
    Q2mRuntime *m = g_q2m;
    if (!m || !m->device || !m->queue || !m->hasSubmittedFrame)
        return -1;
    if (x < 0 || y < 0 || w <= 0 || h <= 0 || (bpp != 3 && bpp != 4) || !out)
        return -1;

    @autoreleasepool {
        uint32_t slot = m->lastSubmittedSlot;
        id<MTLTexture> src = (slot < Q2M_FRAME_SLOTS)
            ? (m->slotPresentTex[slot] ? m->slotPresentTex[slot] : m->frameColor[slot])
            : nil;
        if (!src)
            return -1;
        if ((NSUInteger)x > src.width || (NSUInteger)y > src.height ||
            (NSUInteger)w > src.width - (NSUInteger)x ||
            (NSUInteger)h > src.height - (NSUInteger)y)
            return -1;

        id<MTLCommandBuffer> lastCB = m->slotGameCB[slot];
        if (lastCB)
            [lastCB waitUntilCompleted];

        size_t srcRowBytes = ((size_t)w * 4u + 15u) & ~(size_t)15u;
        size_t totalBytes = srcRowBytes * (size_t)h;
        id<MTLBuffer> staging = [m->device newBufferWithLength:totalBytes
                                                       options:MTLResourceStorageModeShared];
        if (!staging)
            return -1;

        id<MTLCommandBuffer> cb = [m->queue commandBuffer];
        if (!cb)
            return -1;
        cb.label = @"q2m.readPixels";

        id<MTLBlitCommandEncoder> blit = [cb blitCommandEncoder];
        if (!blit)
            return -1;
        [blit copyFromTexture:src
                  sourceSlice:0
                  sourceLevel:0
                 sourceOrigin:MTLOriginMake((NSUInteger)x, (NSUInteger)y, 0)
                   sourceSize:MTLSizeMake((NSUInteger)w, (NSUInteger)h, 1)
                     toBuffer:staging
            destinationOffset:0
       destinationBytesPerRow:srcRowBytes
     destinationBytesPerImage:totalBytes];
        [blit endEncoding];

        [cb commit];
        [cb waitUntilCompleted];
        if (cb.status == MTLCommandBufferStatusError)
            return -1;

        const uint8_t *raw = (const uint8_t *)staging.contents;
        size_t dstRowBytes = ((size_t)w * (size_t)bpp + 3u) & ~(size_t)3u;
        size_t padBytes = dstRowBytes - (size_t)w * (size_t)bpp;
        uint8_t *dstBase = (uint8_t *)out;

        for (int row = 0; row < h; row++) {
            int dstRowIdx = bottom_up ? (h - 1 - row) : row;
            const uint8_t *srcRow = raw + (size_t)row * srcRowBytes;
            uint8_t *dstRow = dstBase + (size_t)dstRowIdx * dstRowBytes;

            if (bpp == 3) {
                for (int col = 0; col < w; col++) {
                    dstRow[col * 3 + 0] = srcRow[col * 4 + 2];
                    dstRow[col * 3 + 1] = srcRow[col * 4 + 1];
                    dstRow[col * 3 + 2] = srcRow[col * 4 + 0];
                }
            } else {
                for (int col = 0; col < w; col++) {
                    dstRow[col * 4 + 0] = srcRow[col * 4 + 2];
                    dstRow[col * 4 + 1] = srcRow[col * 4 + 1];
                    dstRow[col * 4 + 2] = srcRow[col * 4 + 0];
                    dstRow[col * 4 + 3] = srcRow[col * 4 + 3];
                }
            }
            if (padBytes > 0)
                memset(dstRow + (size_t)w * (size_t)bpp, 0, padBytes);
        }

        return 0;
    }
}
