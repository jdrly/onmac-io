/*
Copyright (C) 2026 QL on Mac contributors

This program is free software; you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation; either version 2 of the License, or
(at your option) any later version.
*/

#include "q2m_local.h"

#include <CommonCrypto/CommonDigest.h>
#include <float.h>
#include <mach-o/dyld.h>
#include <stdlib.h>

typedef struct {
    uint64_t key;
    uint32_t idx;
    uint8_t  used;
} Q2mHashSlot;

typedef struct {
    Q2mHashSlot    *slots;
    uint32_t        cap;
    uint32_t        count;
} Q2mHashTable;

static os_unfair_lock s_pipeLock = OS_UNFAIR_LOCK_INIT;
static id<MTLDevice> s_pipeDev = nil;
static id<MTLLibrary> s_pipeLib = nil;

static Q2mHashTable s_psoTable;
static Q2mHashTable s_failedPsos;
static NSMutableArray<id<MTLRenderPipelineState>> *s_psoObjs = nil;

static Q2mHashTable s_fnTable;
static NSMutableArray<id<MTLFunction>> *s_fnObjs = nil;

static Q2mHashTable s_smpTable;
static NSMutableArray<id<MTLSamplerState>> *s_smpObjs = nil;

static id<MTLDepthStencilState> s_dssStates[8];
static id<MTLDepthStencilState> s_dssClearDS = nil;
static id<MTLDepthStencilState> s_dssClearD = nil;
static id<MTLDepthStencilState> s_dssClearS = nil;
static BOOL s_dssReady = NO;
static dispatch_group_t s_psoAsyncGroup = nil;
static atomic_int s_psoAsyncPending = 0;

static id<MTLBinaryArchive> s_binArchive = nil;
static id<MTLDevice> s_binArchiveDev = nil;
static id<MTLLibrary> s_binArchiveLib = nil;
static uint8_t s_binArchiveSamples = 0;
static BOOL s_binArchiveLoaded = NO;
static BOOL s_binArchiveDirty = NO;
static NSString *s_binArchivePath = nil;
static NSString *s_binArchiveMetaPath = nil;
static NSString *s_binArchiveMetaContent = nil;

static inline uint64_t q2m_hash64(uint64_t x)
{
    x ^= x >> 30;
    x *= 0xbf58476d1ce4e5b9ULL;
    x ^= x >> 27;
    x *= 0x94d049bb133111ebULL;
    x ^= x >> 31;
    return x;
}

static void q2m_ht_clear(Q2mHashTable *ht)
{
    if (ht->slots && ht->cap > 0)
        memset(ht->slots, 0, ht->cap * sizeof(Q2mHashSlot));
    ht->count = 0;
}

static BOOL q2m_ht_grow(Q2mHashTable *ht, uint32_t minCap)
{
    uint32_t nextCap = ht->cap ? ht->cap * 2u : minCap;
    if (nextCap < minCap)
        nextCap = minCap;

    Q2mHashSlot *ns = (Q2mHashSlot *)calloc(nextCap, sizeof(Q2mHashSlot));
    if (!ns)
        return NO;

    uint32_t mask = nextCap - 1u;
    for (uint32_t i = 0; i < ht->cap; i++) {
        if (!ht->slots[i].used)
            continue;
        uint32_t pos = (uint32_t)(q2m_hash64(ht->slots[i].key) & mask);
        while (ns[pos].used)
            pos = (pos + 1u) & mask;
        ns[pos] = ht->slots[i];
    }

    free(ht->slots);
    ht->slots = ns;
    ht->cap = nextCap;
    return YES;
}

static BOOL q2m_ht_find(const Q2mHashTable *ht, uint64_t key, uint32_t *outIdx)
{
    if (!ht->slots || ht->cap == 0)
        return NO;

    uint32_t mask = ht->cap - 1u;
    uint32_t pos = (uint32_t)(q2m_hash64(key) & mask);
    for (uint32_t probe = 0; probe < ht->cap; probe++) {
        const Q2mHashSlot *sl = &ht->slots[pos];
        if (!sl->used)
            return NO;
        if (sl->key == key) {
            if (outIdx)
                *outIdx = sl->idx;
            return YES;
        }
        pos = (pos + 1u) & mask;
    }
    return NO;
}

static BOOL q2m_ht_insert(Q2mHashTable *ht, uint64_t key, uint32_t idx, uint32_t initCap)
{
    if (!ht->slots || (ht->count + 1u) * 10u >= ht->cap * 7u) {
        if (!q2m_ht_grow(ht, initCap))
            return NO;
    }

    uint32_t mask = ht->cap - 1u;
    uint32_t pos = (uint32_t)(q2m_hash64(key) & mask);
    while (ht->slots[pos].used) {
        if (ht->slots[pos].key == key) {
            ht->slots[pos].idx = idx;
            return YES;
        }
        pos = (pos + 1u) & mask;
    }

    ht->slots[pos].key = key;
    ht->slots[pos].idx = idx;
    ht->slots[pos].used = 1u;
    ht->count++;
    return YES;
}

static MTLFunctionConstantValues *q2m_make_fc_values(uint32_t fcMask)
{
    MTLFunctionConstantValues *fcs = [MTLFunctionConstantValues new];
    for (NSUInteger i = 0; i < Q2M_FC_COUNT; i++) {
        bool val = (fcMask & Q2M_FC_BIT(i)) != 0;
        [fcs setConstantValue:&val type:MTLDataTypeBool atIndex:i];
    }
    return fcs;
}

static void q2m_set_attr(MTLVertexDescriptor *vd, NSUInteger idx, MTLVertexFormat fmt,
                         NSUInteger off, NSUInteger buf)
{
    vd.attributes[idx].format = fmt;
    vd.attributes[idx].offset = off;
    vd.attributes[idx].bufferIndex = buf;
}

static void q2m_set_layout(MTLVertexDescriptor *vd, NSUInteger buf, NSUInteger stride)
{
    vd.layouts[buf].stride = stride;
    vd.layouts[buf].stepFunction = MTLVertexStepFunctionPerVertex;
    vd.layouts[buf].stepRate = 1;
}

static MTLVertexDescriptor *q2m_make_vertex_desc(q2m_layout_t layout)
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

static void q2m_configure_color_attachment(MTLRenderPipelineColorAttachmentDescriptor *att,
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

static void q2m_build_dss_cache_locked(id<MTLDevice> dev)
{
    if (!dev || s_dssReady)
        return;

    for (uint32_t bits = 0; bits < 8u; bits++) {
        BOOL depthWrite = (bits & 1u) != 0;
        BOOL depthTest = (bits & 2u) != 0;
        BOOL shadowStencil = (bits & 4u) != 0;

        MTLDepthStencilDescriptor *desc = [MTLDepthStencilDescriptor new];
        desc.depthCompareFunction = depthTest ? MTLCompareFunctionLessEqual : MTLCompareFunctionAlways;
        desc.depthWriteEnabled = depthWrite;

        if (shadowStencil) {
            MTLStencilDescriptor *st = [MTLStencilDescriptor new];
            st.stencilCompareFunction = MTLCompareFunctionEqual;
            st.stencilFailureOperation = MTLStencilOperationKeep;
            st.depthFailureOperation = MTLStencilOperationKeep;
            st.depthStencilPassOperation = MTLStencilOperationIncrementClamp;
            st.readMask = 0xffu;
            st.writeMask = 0xffu;
            desc.frontFaceStencil = st;
            desc.backFaceStencil = st;
        }

        s_dssStates[bits] = [dev newDepthStencilStateWithDescriptor:desc];
    }

    MTLStencilDescriptor *clearSt = [MTLStencilDescriptor new];
    clearSt.stencilCompareFunction = MTLCompareFunctionAlways;
    clearSt.stencilFailureOperation = MTLStencilOperationReplace;
    clearSt.depthFailureOperation = MTLStencilOperationReplace;
    clearSt.depthStencilPassOperation = MTLStencilOperationReplace;
    clearSt.readMask = 0xffu;
    clearSt.writeMask = 0xffu;

    MTLDepthStencilDescriptor *dsDesc = [MTLDepthStencilDescriptor new];
    dsDesc.depthCompareFunction = MTLCompareFunctionAlways;
    dsDesc.depthWriteEnabled = YES;
    dsDesc.frontFaceStencil = clearSt;
    dsDesc.backFaceStencil = clearSt;
    s_dssClearDS = [dev newDepthStencilStateWithDescriptor:dsDesc];

    MTLDepthStencilDescriptor *dDesc = [MTLDepthStencilDescriptor new];
    dDesc.depthCompareFunction = MTLCompareFunctionAlways;
    dDesc.depthWriteEnabled = YES;
    s_dssClearD = [dev newDepthStencilStateWithDescriptor:dDesc];

    MTLDepthStencilDescriptor *sDesc = [MTLDepthStencilDescriptor new];
    sDesc.depthCompareFunction = MTLCompareFunctionAlways;
    sDesc.depthWriteEnabled = NO;
    sDesc.frontFaceStencil = clearSt;
    sDesc.backFaceStencil = clearSt;
    s_dssClearS = [dev newDepthStencilStateWithDescriptor:sDesc];

    s_dssReady = YES;
}

static void q2m_binarchive_reset_locked(void)
{
    s_binArchive = nil;
    s_binArchiveDev = nil;
    s_binArchiveLib = nil;
    s_binArchiveSamples = 0;
    s_binArchiveLoaded = NO;
    s_binArchiveDirty = NO;
    s_binArchivePath = nil;
    s_binArchiveMetaPath = nil;
    s_binArchiveMetaContent = nil;
}

static BOOL q2m_binarchive_env_enabled(void)
{
    const char *env = getenv("Q2M_BINARY_ARCHIVE");
    return (!env || !*env || strcmp(env, "0") != 0) ? YES : NO;
}

static NSString *q2m_binarchive_cache_dir(void)
{
    const char *home = getenv("HOME");
    NSString *homeStr = (home && *home) ? [NSString stringWithUTF8String:home] : NSHomeDirectory();
    if (!homeStr || homeStr.length == 0 || ![homeStr hasPrefix:@"/"])
        return nil;
    if ([[homeStr pathComponents] containsObject:@".."])
        return nil;
    NSString *stdHome = [homeStr stringByStandardizingPath];
    if (!stdHome || ![stdHome hasPrefix:@"/"])
        return nil;
    return [stdHome stringByAppendingPathComponent:@"Library/Caches/cz.jandrly.quakeonmac.q2pro.metal"];
}

static NSString *q2m_sha256_file(NSString *path)
{
    if (!path || path.length == 0)
        return nil;
    NSData *data = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:nil];
    if (!data || data.length == 0 || data.length > UINT32_MAX)
        return nil;
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
    char hex[CC_SHA256_DIGEST_LENGTH * 2 + 1];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++)
        snprintf(hex + i * 2, 3, "%02x", digest[i]);
    hex[CC_SHA256_DIGEST_LENGTH * 2] = '\0';
    return [NSString stringWithUTF8String:hex];
}

static NSString *q2m_current_exe_sha256(void)
{
    uint32_t size = 0;
    _NSGetExecutablePath(NULL, &size);
    char *path = malloc(size);
    if (!path)
        return @"unknown";
    char *resolved = _NSGetExecutablePath(path, &size) == 0 ? realpath(path, NULL) : NULL;
    free(path);
    if (!resolved)
        return @"unknown";
    NSString *exePath = [NSString stringWithUTF8String:resolved];
    free(resolved);
    NSString *hash = q2m_sha256_file(exePath);
    return hash ? hash : @"unknown";
}

static id<MTLBinaryArchive> q2m_binarchive_prepare(Q2mRuntime *m, uint8_t samples, BOOL *outWasLoaded)
{
    if (outWasLoaded)
        *outWasLoaded = NO;
    if (!m || !m->device || !m->library || !q2m_binarchive_env_enabled())
        return nil;

    os_unfair_lock_lock(&s_pipeLock);
    if (s_binArchive && s_binArchiveDev == m->device && s_binArchiveLib == m->library &&
        s_binArchiveSamples == samples) {
        id<MTLBinaryArchive> existing = s_binArchive;
        BOOL loaded = s_binArchiveLoaded;
        os_unfair_lock_unlock(&s_pipeLock);
        if (outWasLoaded)
            *outWasLoaded = loaded;
        return existing;
    }
    os_unfair_lock_unlock(&s_pipeLock);

    NSString *cacheDir = q2m_binarchive_cache_dir();
    NSString *libHash = q2m_sha256_file(m->metallibPath);
    if (!cacheDir || !libHash)
        return nil;

    NSFileManager *fm = [NSFileManager defaultManager];
    NSError *dirErr = nil;
    if (![fm createDirectoryAtPath:cacheDir withIntermediateDirectories:YES attributes:nil error:&dirErr]) {
        q2m_logf(false, "q2m: binary archive cache dir unavailable (%s): %s\n",
                 cacheDir.UTF8String, dirErr ? dirErr.localizedDescription.UTF8String : "nil");
        return nil;
    }
    BOOL isDir = NO;
    if (![fm fileExistsAtPath:cacheDir isDirectory:&isDir] || !isDir)
        return nil;

    NSString *arcPath = [cacheDir stringByAppendingPathComponent:
                         [NSString stringWithFormat:@"pso-s%u.binarchive", (unsigned)samples]];
    NSString *metaPath = [cacheDir stringByAppendingPathComponent:
                          [NSString stringWithFormat:@"pso-s%u.meta", (unsigned)samples]];

    NSString *devName = m->device.name ? m->device.name : @"unknown";
    NSString *osVer = [[NSProcessInfo processInfo] operatingSystemVersionString];
    NSString *exeHash = q2m_current_exe_sha256();
    NSString *expectedMeta = [NSString stringWithFormat:@"v2\n%@\n%@\n%@\n%@\n%u\n",
                              devName, osVer ? osVer : @"", libHash, exeHash, (unsigned)samples];

    NSString *storedMeta = [NSString stringWithContentsOfFile:metaPath encoding:NSUTF8StringEncoding error:nil];
    id<MTLBinaryArchive> archive = nil;
    BOOL loaded = NO;

    NSDictionary *arcAttrs = [fm attributesOfItemAtPath:arcPath error:nil];
    BOOL arcIsRegular = (arcAttrs && [arcAttrs[NSFileType] isEqualToString:NSFileTypeRegular]) ? YES : NO;

    if (storedMeta && [storedMeta isEqualToString:expectedMeta] && arcIsRegular && [fm isReadableFileAtPath:arcPath]) {
        MTLBinaryArchiveDescriptor *bdesc = [MTLBinaryArchiveDescriptor new];
        bdesc.url = [NSURL fileURLWithPath:arcPath];
        NSError *loadErr = nil;
        archive = [m->device newBinaryArchiveWithDescriptor:bdesc error:&loadErr];
        if (archive) {
            loaded = YES;
        } else {
            q2m_logf(false, "q2m: binary archive invalid at %s (%s); rebuilding\n",
                     arcPath.UTF8String, loadErr ? loadErr.localizedDescription.UTF8String : "nil");
            [fm removeItemAtPath:arcPath error:nil];
            [fm removeItemAtPath:metaPath error:nil];
        }
    } else if ([fm fileExistsAtPath:arcPath] || [fm fileExistsAtPath:metaPath]) {
        [fm removeItemAtPath:arcPath error:nil];
        [fm removeItemAtPath:metaPath error:nil];
    }

    if (!archive) {
        MTLBinaryArchiveDescriptor *emptyDesc = [MTLBinaryArchiveDescriptor new];
        emptyDesc.url = nil;
        NSError *newErr = nil;
        archive = [m->device newBinaryArchiveWithDescriptor:emptyDesc error:&newErr];
        if (!archive) {
            q2m_logf(false, "q2m: binary archive unavailable: %s\n",
                     newErr ? newErr.localizedDescription.UTF8String : "nil");
            return nil;
        }
    }

    os_unfair_lock_lock(&s_pipeLock);
    s_binArchive = archive;
    s_binArchiveDev = m->device;
    s_binArchiveLib = m->library;
    s_binArchiveSamples = samples;
    s_binArchiveLoaded = loaded;
    s_binArchiveDirty = NO;
    s_binArchivePath = arcPath;
    s_binArchiveMetaPath = metaPath;
    s_binArchiveMetaContent = expectedMeta;
    os_unfair_lock_unlock(&s_pipeLock);

    if (outWasLoaded)
        *outWasLoaded = loaded;
    return archive;
}

static BOOL q2m_binarchive_save(void)
{
    os_unfair_lock_lock(&s_pipeLock);
    id<MTLBinaryArchive> archive = s_binArchive;
    BOOL dirty = s_binArchiveDirty;
    NSString *arcPath = s_binArchivePath;
    NSString *metaPath = s_binArchiveMetaPath;
    NSString *metaContent = s_binArchiveMetaContent;
    os_unfair_lock_unlock(&s_pipeLock);

    if (!archive || !dirty || !arcPath || !metaPath || !metaContent)
        return NO;

    NSString *tmpPath = [NSString stringWithFormat:@"%@.tmp.%d", arcPath, (int)getpid()];
    NSURL *tmpUrl = [NSURL fileURLWithPath:tmpPath];
    NSError *serErr = nil;
    if (![archive serializeToURL:tmpUrl error:&serErr]) {
        [[NSFileManager defaultManager] removeItemAtPath:tmpPath error:nil];
        q2m_logf(false, "q2m: binary archive serialize failed: %s\n",
                 serErr ? serErr.localizedDescription.UTF8String : "nil");
        return NO;
    }

    if (rename(tmpPath.fileSystemRepresentation, arcPath.fileSystemRepresentation) != 0) {
        [[NSFileManager defaultManager] removeItemAtPath:tmpPath error:nil];
        return NO;
    }

    NSError *metaErr = nil;
    if (![metaContent writeToFile:metaPath atomically:YES encoding:NSUTF8StringEncoding error:&metaErr]) {
        [[NSFileManager defaultManager] removeItemAtPath:arcPath error:nil];
        q2m_logf(false, "q2m: binary archive meta write failed: %s\n",
                 metaErr ? metaErr.localizedDescription.UTF8String : "nil");
        return NO;
    }

    os_unfair_lock_lock(&s_pipeLock);
    if (s_binArchive == archive) {
        s_binArchiveDirty = NO;
        s_binArchiveLoaded = YES;
    }
    os_unfair_lock_unlock(&s_pipeLock);
    return YES;
}

void q2m_pipeline_reset_for_library(id<MTLDevice> dev, id<MTLLibrary> lib)
{
    os_unfair_lock_lock(&s_pipeLock);
    if (s_pipeDev != dev) {
        s_pipeDev = dev;
        s_pipeLib = lib;
        q2m_ht_clear(&s_psoTable);
        q2m_ht_clear(&s_failedPsos);
        [s_psoObjs removeAllObjects];
        q2m_ht_clear(&s_fnTable);
        [s_fnObjs removeAllObjects];
        q2m_ht_clear(&s_smpTable);
        [s_smpObjs removeAllObjects];
        for (uint32_t i = 0; i < 8u; i++)
            s_dssStates[i] = nil;
        s_dssClearDS = nil;
        s_dssClearD = nil;
        s_dssClearS = nil;
        s_dssReady = NO;
        q2m_binarchive_reset_locked();
    } else if (s_pipeLib != lib) {
        s_pipeLib = lib;
        q2m_ht_clear(&s_psoTable);
        q2m_ht_clear(&s_failedPsos);
        [s_psoObjs removeAllObjects];
        q2m_ht_clear(&s_fnTable);
        [s_fnObjs removeAllObjects];
        q2m_binarchive_reset_locked();
    }
    os_unfair_lock_unlock(&s_pipeLock);
}

void q2m_pipeline_init(Q2mRuntime *m)
{
    if (!m || !m->device)
        return;

    q2m_pipeline_reset_for_library(m->device, m->library);

    os_unfair_lock_lock(&s_pipeLock);
    if (!s_psoObjs)
        s_psoObjs = [NSMutableArray arrayWithCapacity:256];
    if (!s_fnObjs)
        s_fnObjs = [NSMutableArray arrayWithCapacity:128];
    if (!s_smpObjs)
        s_smpObjs = [NSMutableArray arrayWithCapacity:32];
    if (!s_psoAsyncGroup)
        s_psoAsyncGroup = dispatch_group_create();
    q2m_build_dss_cache_locked(m->device);
    m->psoCount = s_psoTable.count;
    os_unfair_lock_unlock(&s_pipeLock);
}

uint32_t q2m_pipeline_cached_pso_count(void)
{
    os_unfair_lock_lock(&s_pipeLock);
    uint32_t n = s_psoTable.count;
    os_unfair_lock_unlock(&s_pipeLock);
    return n;
}

static id<MTLFunction> q2m_get_specialized_fn(id<MTLLibrary> lib, int stage, int kind,
                                              const char *name, BOOL usesFc, uint32_t fcMask)
{
    if (!lib || !name)
        return nil;

    uint32_t effFc = usesFc ? fcMask : 0u;
    uint64_t fnKey = ((uint64_t)stage << 40) | ((uint64_t)kind << 32) | (uint64_t)effFc;
    uint32_t idx = 0;

    os_unfair_lock_lock(&s_pipeLock);
    if (s_pipeLib == lib && q2m_ht_find(&s_fnTable, fnKey, &idx) && idx < s_fnObjs.count) {
        id<MTLFunction> cached = s_fnObjs[idx];
        os_unfair_lock_unlock(&s_pipeLock);
        return cached;
    }
    os_unfair_lock_unlock(&s_pipeLock);

    NSError *err = nil;
    id<MTLFunction> fn = nil;
    if (usesFc) {
        MTLFunctionConstantValues *fcs = q2m_make_fc_values(effFc);
        fn = [lib newFunctionWithName:@(name) constantValues:fcs error:&err];
    } else {
        fn = [lib newFunctionWithName:@(name)];
    }

    if (!fn) {
        q2m_logf(true, "q2m: failed specializing shader '%s' (fc=0x%06x): %s\n",
                 name, effFc, err ? err.localizedDescription.UTF8String : "nil");
        return nil;
    }

    os_unfair_lock_lock(&s_pipeLock);
    if (s_pipeLib == lib) {
        if (q2m_ht_find(&s_fnTable, fnKey, &idx) && idx < s_fnObjs.count) {
            fn = s_fnObjs[idx];
        } else {
            if (!s_fnObjs)
                s_fnObjs = [NSMutableArray arrayWithCapacity:128];
            uint32_t newIdx = (uint32_t)s_fnObjs.count;
            if (q2m_ht_insert(&s_fnTable, fnKey, newIdx, 256u))
                [s_fnObjs addObject:fn];
        }
    }
    os_unfair_lock_unlock(&s_pipeLock);
    return fn;
}

static MTLRenderPipelineDescriptor *q2m_make_pso_descriptor(Q2mRuntime *m, q2m_pso_key_t key)
{
    const char *vsName = q2m_vs_entry_name((q2m_vs_t)key.vs);
    const char *fsName = q2m_fs_entry_name((q2m_fs_t)key.fs);
    if (!vsName)
        return nil;

    BOOL vsFc = (key.vs != Q2M_VS_FULLSCREEN) ? YES : NO;
    id<MTLFunction> vs = q2m_get_specialized_fn(m->library, 0, (int)key.vs, vsName, vsFc, key.fc);
    if (!vs)
        return nil;

    id<MTLFunction> fs = nil;
    if (fsName) {
        BOOL fsFc = (key.fs == Q2M_FS_MAIN || key.fs == Q2M_FS_CLEAR) ? YES : NO;
        fs = q2m_get_specialized_fn(m->library, 1, (int)key.fs, fsName, fsFc, key.fc);
        if (!fs)
            return nil;
    }

    MTLRenderPipelineDescriptor *desc = [MTLRenderPipelineDescriptor new];
    desc.vertexFunction = vs;
    desc.fragmentFunction = fs;
    desc.vertexDescriptor = q2m_make_vertex_desc((q2m_layout_t)key.layout);
    desc.rasterSampleCount = key.samples ? (NSUInteger)key.samples : 1u;

    MTLColorWriteMask wmask = (key.wmask == 0) ? MTLColorWriteMaskNone : MTLColorWriteMaskAll;
    q2m_configure_color_attachment(desc.colorAttachments[0], m->colorFormat, (q2m_blend_t)key.blend, wmask);

    if (key.target == Q2M_TGT_SCENE_BLOOM) {
        MTLColorWriteMask bmask = (key.fc & Q2M_FC_BIT(Q2M_FC_BLOOM_GEN)) ? wmask : MTLColorWriteMaskNone;
        q2m_configure_color_attachment(desc.colorAttachments[1], m->colorFormat, (q2m_blend_t)key.blend, bmask);
    }

    if (key.target != Q2M_TGT_QUARTER_0 && key.target != Q2M_TGT_QUARTER_1 && key.target != Q2M_TGT_PRESENT) {
        desc.depthAttachmentPixelFormat = m->depthFormat;
        desc.stencilAttachmentPixelFormat = m->depthFormat;
    }

    return desc;
}

static void q2m_cache_failed_pso(id<MTLDevice> dev, id<MTLLibrary> lib, uint64_t packed)
{
    os_unfair_lock_lock(&s_pipeLock);
    if (s_pipeDev == dev && s_pipeLib == lib)
        q2m_ht_insert(&s_failedPsos, packed, 0, 16u);
    os_unfair_lock_unlock(&s_pipeLock);
}

static BOOL q2m_lookup_pso_locked(Q2mRuntime *m, uint64_t packed, id<MTLRenderPipelineState> *out)
{
    if (s_pipeDev != m->device || s_pipeLib != m->library)
        return NO;
    uint32_t idx;
    if (q2m_ht_find(&s_psoTable, packed, &idx)) {
        *out = s_psoObjs[idx];
        return YES;
    }
    *out = nil;
    return q2m_ht_find(&s_failedPsos, packed, NULL);
}

static id<MTLRenderPipelineState> q2m_pipeline_create_pso_internal(Q2mRuntime *m, q2m_pso_key_t key,
                                                                   BOOL isRuntimeDraw,
                                                                   id<MTLBinaryArchive> archive,
                                                                   BOOL recordToArchive)
{
    if (!m || !m->device || !m->library)
        return nil;

    uint64_t packed = q2m_pso_key_pack(key);
    uint32_t idx = 0;
    id<MTLRenderPipelineState> cached;

    os_unfair_lock_lock(&s_pipeLock);
    if (q2m_lookup_pso_locked(m, packed, &cached)) {
        os_unfair_lock_unlock(&s_pipeLock);
        return cached;
    }
    if (!archive && q2m_binarchive_env_enabled() && s_binArchive && s_binArchiveLoaded &&
        s_binArchiveDev == m->device && s_binArchiveLib == m->library &&
        s_binArchiveSamples == (key.samples ? key.samples : 1u)) {
        archive = s_binArchive;
    }
    os_unfair_lock_unlock(&s_pipeLock);

    if (isRuntimeDraw && atomic_load_explicit(&s_psoAsyncPending, memory_order_acquire) > 0) {
        q2m_pso_wait_async();
        os_unfair_lock_lock(&s_pipeLock);
        if (q2m_lookup_pso_locked(m, packed, &cached)) {
            os_unfair_lock_unlock(&s_pipeLock);
            return cached;
        }
        os_unfair_lock_unlock(&s_pipeLock);
    }

    MTLRenderPipelineDescriptor *desc = q2m_make_pso_descriptor(m, key);
    if (!desc) {
        q2m_cache_failed_pso(m->device, m->library, packed);
        return nil;
    }

    if (archive && recordToArchive) {
        if ([archive addRenderPipelineFunctionsWithDescriptor:desc error:nil]) {
            os_unfair_lock_lock(&s_pipeLock);
            if (s_binArchive == archive)
                s_binArchiveDirty = YES;
            os_unfair_lock_unlock(&s_pipeLock);
        }
    }

    if (archive)
        desc.binaryArchives = @[ archive ];

    NSError *err = nil;
    id<MTLRenderPipelineState> pso = [m->device newRenderPipelineStateWithDescriptor:desc error:&err];
    if (!pso && archive) {
        desc.binaryArchives = nil;
        err = nil;
        pso = [m->device newRenderPipelineStateWithDescriptor:desc error:&err];
    }
    if (!pso) {
        q2m_cache_failed_pso(m->device, m->library, packed);
        char keyStr[160];
        q2m_pso_key_format(key, keyStr, sizeof(keyStr));
        q2m_logf(true, "q2m: failed creating PSO [%s]: %s\n",
                 keyStr, err ? err.localizedDescription.UTF8String : "nil");
        atomic_store(&m->hadError, true);
        return nil;
    }

    BOOL inserted = NO;
    os_unfair_lock_lock(&s_pipeLock);
    if (s_pipeDev == m->device && s_pipeLib == m->library) {
        if (q2m_ht_find(&s_psoTable, packed, &idx) && idx < s_psoObjs.count) {
            pso = s_psoObjs[idx];
        } else {
            if (!s_psoObjs)
                s_psoObjs = [NSMutableArray arrayWithCapacity:256];
            uint32_t newIdx = (uint32_t)s_psoObjs.count;
            if (q2m_ht_insert(&s_psoTable, packed, newIdx, 512u)) {
                [s_psoObjs addObject:pso];
                inserted = YES;
            }
        }
        m->psoCount = s_psoTable.count;
    }
    os_unfair_lock_unlock(&s_pipeLock);

    if (isRuntimeDraw && inserted) {
        char keyStr[160];
        q2m_pso_key_format(key, keyStr, sizeof(keyStr));
        q2m_logf(false, "q2m: pso miss %s\n", keyStr);
        if (m->framesRendered > 0)
            m->psoAfterFrame1++;
    }

    return pso;
}

id<MTLRenderPipelineState> q2m_pipeline_get_pso(Q2mRuntime *m, q2m_pso_key_t key, BOOL isRuntimeDraw)
{
    return q2m_pipeline_create_pso_internal(m, key, isRuntimeDraw, nil, NO);
}

id<MTLDepthStencilState> q2m_pipeline_get_dss(Q2mRuntime *m, q2m_dss_t dss)
{
    if (!m || !m->device)
        return nil;

    os_unfair_lock_lock(&s_pipeLock);
    if (!s_dssReady)
        q2m_build_dss_cache_locked(m->device);

    id<MTLDepthStencilState> res = nil;
    switch (dss) {
    case Q2M_DSS_DEFAULT:
        res = s_dssStates[3];
        break;
    case Q2M_DSS_NO_WRITE:
        res = s_dssStates[2];
        break;
    case Q2M_DSS_NO_TEST:
    case Q2M_DSS_NO_TEST_NO_WRITE:
        res = s_dssStates[0];
        break;
    case Q2M_DSS_SHADOW:
        res = s_dssStates[7];
        break;
    case Q2M_DSS_SHADOW_NO_WRITE:
        res = s_dssStates[6];
        break;
    case Q2M_DSS_CLEAR:
        res = s_dssClearDS;
        break;
    }
    os_unfair_lock_unlock(&s_pipeLock);
    return res;
}

id<MTLDepthStencilState> q2m_pipeline_get_clear_dss(Q2mRuntime *m, BOOL clearDepth, BOOL clearStencil)
{
    if (!m || !m->device)
        return nil;

    os_unfair_lock_lock(&s_pipeLock);
    if (!s_dssReady)
        q2m_build_dss_cache_locked(m->device);

    id<MTLDepthStencilState> res = s_dssStates[0];
    if (clearDepth && clearStencil)
        res = s_dssClearDS;
    else if (clearDepth)
        res = s_dssClearD;
    else if (clearStencil)
        res = s_dssClearS;
    os_unfair_lock_unlock(&s_pipeLock);
    return res;
}

static uint64_t q2m_sampler_key_pack(q2m_sampler_t s)
{
    uint32_t aniso = s.max_aniso < 1 ? 1u : (s.max_aniso > 16 ? 16u : (uint32_t)s.max_aniso);
    uint64_t k = 0;
    k |= (uint64_t)(s.min_filter & 1u);
    k |= (uint64_t)(s.mag_filter & 1u) << 1;
    k |= (uint64_t)(s.mip_filter & 3u) << 2;
    k |= (uint64_t)(s.wrap & 1u) << 4;
    k |= (uint64_t)aniso << 8;
    k |= (uint64_t)s.max_level << 16;
    return k;
}

id<MTLSamplerState> q2m_pipeline_get_sampler(Q2mRuntime *m, q2m_sampler_t sampler)
{
    if (!m || !m->device)
        return nil;

    uint64_t key = q2m_sampler_key_pack(sampler);
    uint32_t idx = 0;

    os_unfair_lock_lock(&s_pipeLock);
    if (s_pipeDev == m->device && q2m_ht_find(&s_smpTable, key, &idx) && idx < s_smpObjs.count) {
        id<MTLSamplerState> cached = s_smpObjs[idx];
        os_unfair_lock_unlock(&s_pipeLock);
        return cached;
    }
    os_unfair_lock_unlock(&s_pipeLock);

    MTLSamplerDescriptor *desc = [MTLSamplerDescriptor new];
    desc.minFilter = (sampler.min_filter == Q2M_FILTER_NEAREST)
                     ? MTLSamplerMinMagFilterNearest : MTLSamplerMinMagFilterLinear;
    desc.magFilter = (sampler.mag_filter == Q2M_FILTER_NEAREST)
                     ? MTLSamplerMinMagFilterNearest : MTLSamplerMinMagFilterLinear;
    if (sampler.mip_filter == Q2M_MIP_LINEAR)
        desc.mipFilter = MTLSamplerMipFilterLinear;
    else if (sampler.mip_filter == Q2M_MIP_NEAREST)
        desc.mipFilter = MTLSamplerMipFilterNearest;
    else
        desc.mipFilter = MTLSamplerMipFilterNotMipmapped;

    MTLSamplerAddressMode addr = (sampler.wrap == Q2M_WRAP_REPEAT)
                                 ? MTLSamplerAddressModeRepeat : MTLSamplerAddressModeClampToEdge;
    desc.sAddressMode = addr;
    desc.tAddressMode = addr;
    desc.rAddressMode = addr;

    NSUInteger aniso = sampler.max_aniso < 1 ? 1u : (sampler.max_aniso > 16 ? 16u : (NSUInteger)sampler.max_aniso);
    desc.maxAnisotropy = aniso;
    desc.lodMinClamp = 0.0f;
    desc.lodMaxClamp = (sampler.max_level > 0) ? (float)sampler.max_level : FLT_MAX;
    desc.normalizedCoordinates = YES;

    id<MTLSamplerState> smp = [m->device newSamplerStateWithDescriptor:desc];
    if (!smp) {
        atomic_store(&m->hadError, true);
        return nil;
    }

    os_unfair_lock_lock(&s_pipeLock);
    if (s_pipeDev == m->device) {
        if (q2m_ht_find(&s_smpTable, key, &idx) && idx < s_smpObjs.count) {
            smp = s_smpObjs[idx];
        } else {
            if (!s_smpObjs)
                s_smpObjs = [NSMutableArray arrayWithCapacity:32];
            uint32_t newIdx = (uint32_t)s_smpObjs.count;
            if (q2m_ht_insert(&s_smpTable, key, newIdx, 64u))
                [s_smpObjs addObject:smp];
        }
    }
    os_unfair_lock_unlock(&s_pipeLock);
    return smp;
}

typedef struct {
    __unsafe_unretained Q2mRuntime *m;
    __unsafe_unretained id<MTLBinaryArchive> archive;
    BOOL     recordToArchive;
    BOOL     async;
    size_t   total;
    size_t   created;
    size_t   failed;
} Q2mPrecreateCtx;

static void q2m_precreate_cb(q2m_pso_key_t key, void *rawCtx)
{
    Q2mPrecreateCtx *ctx = (Q2mPrecreateCtx *)rawCtx;
    Q2mRuntime *m = ctx->m;
    ctx->total++;

    uint64_t packed = q2m_pso_key_pack(key);
    os_unfair_lock_lock(&s_pipeLock);
    BOOL exists = (s_pipeDev == m->device && s_pipeLib == m->library &&
                   (q2m_ht_find(&s_psoTable, packed, NULL) || q2m_ht_find(&s_failedPsos, packed, NULL)));
    os_unfair_lock_unlock(&s_pipeLock);
    if (exists)
        return;

    if (!ctx->async) {
        if (q2m_pipeline_create_pso_internal(m, key, NO, ctx->archive, ctx->recordToArchive))
            ctx->created++;
        else
            ctx->failed++;
        return;
    }

    MTLRenderPipelineDescriptor *desc = q2m_make_pso_descriptor(m, key);
    if (!desc) {
        q2m_cache_failed_pso(m->device, m->library, packed);
        ctx->failed++;
        return;
    }

    id<MTLDevice> dev = m->device;
    id<MTLLibrary> lib = m->library;
    __weak Q2mRuntime *weakM = m;
    dispatch_group_t grp = s_psoAsyncGroup;
    if (grp) {
        atomic_fetch_add_explicit(&s_psoAsyncPending, 1, memory_order_release);
        dispatch_group_enter(grp);
    }
    ctx->created++;
    [dev newRenderPipelineStateWithDescriptor:desc completionHandler:^(id<MTLRenderPipelineState> pso, NSError *err) {
        if (!pso) {
            q2m_cache_failed_pso(dev, lib, packed);
            char keyStr[160];
            q2m_pso_key_format(key, keyStr, sizeof(keyStr));
            q2m_logf(true, "q2m: async PSO failed [%s]: %s\n",
                     keyStr, err ? err.localizedDescription.UTF8String : "nil");
        } else {
            os_unfair_lock_lock(&s_pipeLock);
            if (s_pipeDev == dev && s_pipeLib == lib && !q2m_ht_find(&s_psoTable, packed, NULL)) {
                if (!s_psoObjs)
                    s_psoObjs = [NSMutableArray arrayWithCapacity:256];
                uint32_t newIdx = (uint32_t)s_psoObjs.count;
                if (q2m_ht_insert(&s_psoTable, packed, newIdx, 512u))
                    [s_psoObjs addObject:pso];
            }
            Q2mRuntime *live = weakM;
            if (live)
                live->psoCount = s_psoTable.count;
            os_unfair_lock_unlock(&s_pipeLock);
        }
        if (grp) {
            atomic_fetch_sub_explicit(&s_psoAsyncPending, 1, memory_order_release);
            dispatch_group_leave(grp);
        }
    }];
}

void q2m_pso_wait_async(void)
{
    os_unfair_lock_lock(&s_pipeLock);
    dispatch_group_t grp = s_psoAsyncGroup;
    os_unfair_lock_unlock(&s_pipeLock);
    if (grp)
        dispatch_group_wait(grp, DISPATCH_TIME_FOREVER);
    Q2mRuntime *m = g_q2m;
    if (m)
        m->psoCount = q2m_pipeline_cached_pso_count();
}

void q2m_pso_precreate(const q2m_variant_cfg_t *cfg, bool async)
{
    Q2mRuntime *m = g_q2m;
    if (!m || !m->device || !m->library)
        return;

    @autoreleasepool {
        q2m_variant_cfg_t normCfg = {
            .fog     = cfg ? cfg->fog : false,
            .bloom   = cfg ? cfg->bloom : false,
            .samples = (uint8_t)m->msaaSamples,
        };
        if (cfg && cfg->samples > 0 && [m->device supportsTextureSampleCount:(NSUInteger)cfg->samples])
            normCfg.samples = cfg->samples;

        BOOL isCore = (!normCfg.fog && !normCfg.bloom) ? YES : NO;
        BOOL archiveEnabled = q2m_binarchive_env_enabled();
        BOOL archiveWasLoaded = NO;
        id<MTLBinaryArchive> archive = nil;
        if (isCore && !async && archiveEnabled)
            archive = q2m_binarchive_prepare(m, normCfg.samples, &archiveWasLoaded);

        double t0 = CACurrentMediaTime();
        Q2mPrecreateCtx ctx = {
            .m               = m,
            .archive         = archive,
            .recordToArchive = (archive && !archiveWasLoaded) ? YES : NO,
            .async           = async ? YES : NO,
            .total           = 0,
            .created         = 0,
            .failed          = 0,
        };
        q2m_variants_enumerate(&normCfg, q2m_precreate_cb, &ctx);
        BOOL archiveSaved = NO;
        if (isCore && !async && archive && !archiveWasLoaded && ctx.failed == 0)
            archiveSaved = q2m_binarchive_save();
        double elapsedMs = (CACurrentMediaTime() - t0) * 1000.0;
        m->psoCount = q2m_pipeline_cached_pso_count();

        if (isCore) {
            const char *archState = !archiveEnabled ? "off"
                                    : !archive ? "unavail"
                                    : archiveWasLoaded ? "hit"
                                    : archiveSaved ? "saved" : "miss";
            q2m_logf(false, "q2m: pso core=%zu ms=%.2f created=%zu cached=%zu failed=%zu samples=%u archive=%s\n",
                     ctx.total, elapsedMs, ctx.created, ctx.total - ctx.created, ctx.failed,
                     (unsigned)normCfg.samples, archState);
        } else {
            const char *tier = (normCfg.fog && normCfg.bloom) ? "all"
                               : normCfg.fog ? "fog" : "bloom";
            q2m_logf(false, "q2m: pso tier=%s count=%zu ms=%.2f queued=%zu async=%d samples=%u\n",
                     tier, ctx.total, elapsedMs, ctx.created, async ? 1 : 0,
                     (unsigned)normCfg.samples);
        }
    }
}
