/*
 * mtl_buffers.m - Metal api_buffers_t: 3-slot shared rings and private untracked static GPU buffers.
 * License: GPL-2.0-or-later
 */

#include "mtl_local.h"

typedef struct {
	qbool         valid;
	qbool         isRing;
	buffertype_t  type;
	bufferusage_t usage;
	size_t        slotSize;
	size_t        allocSize;
	char          name[64];
} q1m_buf_slot_t;

static q1m_buf_slot_t s_buffers[r_buffer_count];
static id<MTLBuffer>  s_bufObjs[r_buffer_count];
static r_buffer_id    s_boundVertex = r_buffer_none;
static r_buffer_id    s_boundIndex = r_buffer_none;
static r_buffer_id    s_boundUniform = r_buffer_none;
static r_buffer_id    s_boundIndirect = r_buffer_none;

static size_t q1m_align_slot_size(buffertype_t type, size_t size)
{
	size_t align = 4u;

	if (size == 0) {
		size = 4u;
	}
	if (type == buffertype_uniform) {
		align = (glConfig.uniformBufferOffsetAlignment > 0) ? (size_t)glConfig.uniformBufferOffsetAlignment : 256u;
	}
	else if (type == buffertype_storage) {
		align = (glConfig.shaderStorageBufferOffsetAlignment > 0) ? (size_t)glConfig.shaderStorageBufferOffsetAlignment : 256u;
	}
	if (align > 1u) {
		return ((size + align - 1u) / align) * align;
	}
	return size;
}

static qbool q1m_usage_is_ring(bufferusage_t usage)
{
	return (usage == bufferusage_once_per_frame || usage == bufferusage_reuse_per_frame) ? true : false;
}

_Static_assert(sizeof(vbo_model_vert_t) == sizeof(Q1M_AliasModelVert), "vbo_model_vert_t / Q1M_AliasModelVert size mismatch");

static void q1m_buf_blit_upload(Q1MRuntime *m, id<MTLBuffer> dstBuf, size_t dstOffset, const void *data, size_t size, BOOL syncBeforeWrite, BOOL rotateAliasTriangles)
{
	if (!m || !m->device || !m->queue || !dstBuf || !data || size == 0) {
		return;
	}

	@autoreleasepool {
		if (syncBeforeWrite) {
			q1m_device_ensure_finished(m);
		}
		id<MTLBuffer> stage = [m->device newBufferWithLength:size
		                                             options:MTLResourceStorageModeShared];
		if (!stage) {
			return;
		}
		stage.label = @"q1m.bufStage";
		if (rotateAliasTriangles && dstOffset == 0 && (size % sizeof(Q1M_AliasModelVert)) == 0) {
			size_t numVerts = size / sizeof(Q1M_AliasModelVert);
			const Q1M_AliasModelVert *srcVerts = (const Q1M_AliasModelVert *)data;
			Q1M_AliasModelVert *dstVerts = (Q1M_AliasModelVert *)stage.contents;
			if (numVerts >= 7u && ((numVerts - 4u) % 3u) == 0) {
				memcpy(dstVerts, srcVerts, 4u * sizeof(Q1M_AliasModelVert));
				for (size_t v = 4u; v + 2u < numVerts; v += 3u) {
					dstVerts[v + 0u] = srcVerts[v + 2u];
					dstVerts[v + 1u] = srcVerts[v + 0u];
					dstVerts[v + 2u] = srcVerts[v + 1u];
				}
			}
			else {
				memcpy(dstVerts, srcVerts, size);
			}
		}
		else {
			memcpy(stage.contents, data, size);
		}

		id<MTLCommandBuffer> cb = [m->queue commandBuffer];
		if (!cb) {
			return;
		}
		cb.label = @"q1m.bufUpload";

		id<MTLBlitCommandEncoder> blit = [cb blitCommandEncoder];
		if (!blit) {
			return;
		}
		[blit copyFromBuffer:stage
		        sourceOffset:0
		            toBuffer:dstBuf
		   destinationOffset:dstOffset
		                size:size];
		[blit endEncoding];

		[cb commit];
		[cb waitUntilCompleted];
	}
}

void q1m_buffers_init(Q1MRuntime *m)
{
	uint32_t i;

	if (!m) {
		return;
	}
	for (i = 0; i < Q1M_FRAME_SLOTS; i++) {
		m->transientVtxBuf[i] = nil;
		m->transientVtxSize[i] = 0;
		m->transientVtxOffset[i] = 0;
	}
}

void q1m_buffers_begin_slot(Q1MRuntime *m, uint32_t slot)
{
	if (!m || slot >= Q1M_FRAME_SLOTS) {
		return;
	}
	m->transientVtxOffset[slot] = 0;
}

void q1m_buffers_shutdown(Q1MRuntime *m)
{
	@autoreleasepool {
		int i;

		for (i = 0; i < r_buffer_count; i++) {
			s_bufObjs[i] = nil;
		}
		memset(s_buffers, 0, sizeof(s_buffers));
		s_boundVertex = r_buffer_none;
		s_boundIndex = r_buffer_none;
		s_boundUniform = r_buffer_none;
		s_boundIndirect = r_buffer_none;

		if (m) {
			for (uint32_t s = 0; s < Q1M_FRAME_SLOTS; s++) {
				m->transientVtxBuf[s] = nil;
				m->transientVtxSize[s] = 0;
				m->transientVtxOffset[s] = 0;
			}
		}
	}
}

id<MTLBuffer> q1m_buffer_mtl(r_buffer_id buf_id)
{
	if (buf_id <= r_buffer_none || buf_id >= r_buffer_count || !s_buffers[buf_id].valid) {
		return nil;
	}
	return s_bufObjs[buf_id];
}

size_t q1m_buffer_slot_offset(r_buffer_id buf_id)
{
	if (buf_id <= r_buffer_none || buf_id >= r_buffer_count || !s_buffers[buf_id].valid) {
		return 0;
	}
	if (!s_buffers[buf_id].isRing) {
		return 0;
	}
	uint32_t slot = g_q1m ? (g_q1m->frameSlot % Q1M_FRAME_SLOTS) : (uint32_t)(glConfig.tripleBufferIndex % 3);
	return s_buffers[buf_id].slotSize * (size_t)slot;
}

size_t q1m_buffer_slot_size(r_buffer_id buf_id)
{
	if (buf_id <= r_buffer_none || buf_id >= r_buffer_count || !s_buffers[buf_id].valid) {
		return 0;
	}
	return s_buffers[buf_id].slotSize;
}

r_buffer_id q1m_buffer_bound_element_array(void)
{
	return s_boundIndex;
}

uint64_t q1m_buffers_ring_slot_bytes(void)
{
	uint64_t total = 0;
	int i;

	for (i = r_buffer_none + 1; i < r_buffer_count; i++) {
		if (s_buffers[i].valid && s_buffers[i].isRing) {
			total += (uint64_t)s_buffers[i].slotSize;
		}
	}
	if (g_q1m) {
		uint32_t maxTransient = 0;
		for (uint32_t s = 0; s < Q1M_FRAME_SLOTS; s++) {
			if (g_q1m->transientVtxSize[s] > maxTransient) {
				maxTransient = g_q1m->transientVtxSize[s];
			}
		}
		total += (uint64_t)maxTransient;
	}
	return total;
}

void *q1m_alloc_transient_vtx(Q1MRuntime *m, size_t bytes,
                              id<MTLBuffer> __autoreleasing *outBuf,
                              NSUInteger *outOffset)
{
	if (!m || !m->device || bytes == 0) {
		return NULL;
	}

	uint32_t slot = m->frameSlot % Q1M_FRAME_SLOTS;
	uint32_t alignedOff = (m->transientVtxOffset[slot] + 15u) & ~15u;
	size_t alignedSize = (bytes + 15u) & ~(size_t)15u;

	if (alignedSize > Q1M_TRANSIENT_VTX_MAX) {
		return NULL;
	}

	if (!m->transientVtxBuf[slot] || (size_t)alignedOff + alignedSize > (size_t)m->transientVtxSize[slot]) {
		uint32_t newSize = m->transientVtxSize[slot] ? m->transientVtxSize[slot] : Q1M_TRANSIENT_VTX_DEFAULT;
		while ((size_t)newSize < alignedSize && newSize < Q1M_TRANSIENT_VTX_MAX) {
			newSize <<= 1;
		}
		if ((size_t)newSize < alignedSize) {
			newSize = (uint32_t)alignedSize;
		}
		if (newSize > Q1M_TRANSIENT_VTX_MAX) {
			newSize = Q1M_TRANSIENT_VTX_MAX;
		}
		if (m->transientVtxBuf[slot]) {
			q1m_device_retire_object(m, m->transientVtxBuf[slot]);
		}
		id<MTLBuffer> buf = [m->device newBufferWithLength:(NSUInteger)newSize
		                                           options:(MTLResourceStorageModeShared |
		                                                    MTLResourceHazardTrackingModeUntracked)];
		if (!buf) {
			return NULL;
		}
		buf.label = [NSString stringWithFormat:@"q1m.transientVtx[%u]", slot];
		m->transientVtxBuf[slot] = buf;
		m->transientVtxSize[slot] = newSize;
		m->transientVtxOffset[slot] = 0;
		alignedOff = 0;
	}

	m->transientVtxOffset[slot] = alignedOff + (uint32_t)alignedSize;
	if (outBuf) {
		*outBuf = m->transientVtxBuf[slot];
	}
	if (outOffset) {
		*outOffset = (NSUInteger)alignedOff;
	}
	return (byte *)m->transientVtxBuf[slot].contents + alignedOff;
}

static void MTL_Buf_InitialiseState(void)
{
	q1m_buffers_shutdown(g_q1m);
	R_BindVertexArrayElementBuffer(r_buffer_none);
	R_InitialiseVAOState();
}

static void MTL_Buf_StartFrame(void)
{
	q1m_device_begin_frame(g_q1m);
	g_q1m_counters.passes++;
}

static void MTL_Buf_EndFrame(void)
{
	q1m_device_end_frame(g_q1m);
}

static qbool MTL_Buf_FrameReady(void)
{
	if (!g_q1m || g_q1m->frameActive) {
		return true;
	}
	id<MTLCommandBuffer> cb = g_q1m->slotGameCB[g_q1m->frameSlot];
	if (cb && cb.status < MTLCommandBufferStatusCompleted) {
		return false;
	}
	return true;
}

static size_t MTL_Buf_Size(r_buffer_id buf_id)
{
	return q1m_buffer_slot_size(buf_id);
}

static qbool MTL_Buf_Create(r_buffer_id buf_id, buffertype_t type, const char *name, int size, void *data, bufferusage_t usage)
{
	Q1MRuntime *m = g_q1m;
	qbool isRing;
	size_t slotSize;
	size_t allocSize;
	MTLResourceOptions opts;
	id<MTLBuffer> newBuf;

	if (buf_id <= r_buffer_none || buf_id >= r_buffer_count || size <= 0) {
		return false;
	}
	if (!m || !m->device) {
		return false;
	}

	@autoreleasepool {
		if (s_bufObjs[buf_id]) {
			q1m_device_retire_object(m, s_bufObjs[buf_id]);
			s_bufObjs[buf_id] = nil;
		}
		if (s_boundVertex == buf_id) {
			s_boundVertex = r_buffer_none;
		}
		if (s_boundIndex == buf_id) {
			s_boundIndex = r_buffer_none;
			R_BindVertexArrayElementBuffer(r_buffer_none);
		}
		if (s_boundUniform == buf_id) {
			s_boundUniform = r_buffer_none;
		}
		if (s_boundIndirect == buf_id) {
			s_boundIndirect = r_buffer_none;
		}
		R_BufferInvalidateBoundState(buf_id);

		isRing = q1m_usage_is_ring(usage);
		slotSize = q1m_align_slot_size(type, (size_t)size);
		allocSize = isRing ? (slotSize * Q1M_FRAME_SLOTS) : slotSize;

		if (isRing) {
			opts = MTLResourceStorageModeShared | MTLResourceHazardTrackingModeUntracked;
		}
		else {
			opts = MTLResourceStorageModePrivate | MTLResourceHazardTrackingModeUntracked;
		}

		newBuf = [m->device newBufferWithLength:allocSize options:opts];
		if (!newBuf) {
			return false;
		}
		newBuf.label = [NSString stringWithFormat:@"q1m.buf.%s", (name && name[0]) ? name : "unnamed"];

		memset(&s_buffers[buf_id], 0, sizeof(s_buffers[buf_id]));
		s_buffers[buf_id].valid = true;
		s_buffers[buf_id].isRing = isRing;
		s_buffers[buf_id].type = type;
		s_buffers[buf_id].usage = usage;
		s_buffers[buf_id].slotSize = slotSize;
		s_buffers[buf_id].allocSize = allocSize;
		strlcpy(s_buffers[buf_id].name, (name && name[0]) ? name : "?", sizeof(s_buffers[buf_id].name));
		s_bufObjs[buf_id] = newBuf;

		if (isRing) {
			memset(newBuf.contents, 0, allocSize);
			if (data) {
				size_t off = q1m_buffer_slot_offset(buf_id);
				memcpy((byte *)newBuf.contents + off, data, (size_t)size);
			}
		}
		else if (data) {
			q1m_buf_blit_upload(m, newBuf, 0, data, (size_t)size, NO,
				(buf_id == r_buffer_aliasmodel_vertex_data) ? YES : NO);
		}

		if (type == buffertype_index) {
			s_boundIndex = buf_id;
			R_BindVertexArrayElementBuffer(buf_id);
		}
		g_q1m_counters.buffers_created++;
	}
	return true;
}

static uintptr_t MTL_Buf_BufferOffset(r_buffer_id buf_id)
{
	return (uintptr_t)q1m_buffer_slot_offset(buf_id);
}

static void MTL_Buf_Bind(r_buffer_id buf_id)
{
	if (buf_id <= r_buffer_none || buf_id >= r_buffer_count || !s_buffers[buf_id].valid) {
		return;
	}
	switch (s_buffers[buf_id].type) {
		case buffertype_vertex:
			s_boundVertex = buf_id;
			break;
		case buffertype_index:
			s_boundIndex = buf_id;
			R_BindVertexArrayElementBuffer(buf_id);
			break;
		case buffertype_uniform:
			s_boundUniform = buf_id;
			break;
		case buffertype_indirect:
			s_boundIndirect = buf_id;
			break;
		default:
			break;
	}
}

static void MTL_Buf_BindBase(r_buffer_id buf_id, unsigned int index)
{
	(void)buf_id;
	(void)index;
}

static void MTL_Buf_BindRange(r_buffer_id buf_id, unsigned int index, ptrdiff_t offset, int size)
{
	(void)buf_id;
	(void)index;
	(void)offset;
	(void)size;
}

static void MTL_Buf_UnBind(buffertype_t type)
{
	switch (type) {
		case buffertype_vertex:
			s_boundVertex = r_buffer_none;
			break;
		case buffertype_index:
			s_boundIndex = r_buffer_none;
			break;
		case buffertype_uniform:
			s_boundUniform = r_buffer_none;
			break;
		case buffertype_indirect:
			s_boundIndirect = r_buffer_none;
			break;
		default:
			break;
	}
}

static void MTL_Buf_Update(r_buffer_id buf_id, int size, void *data)
{
	@autoreleasepool {
		if (buf_id <= r_buffer_none || buf_id >= r_buffer_count || !s_buffers[buf_id].valid || !data || size <= 0) {
			return;
		}
		if ((size_t)size > s_buffers[buf_id].slotSize) {
			if (!MTL_Buf_Create(buf_id, s_buffers[buf_id].type, s_buffers[buf_id].name, size, data, s_buffers[buf_id].usage)) {
				return;
			}
			g_q1m_counters.buffer_updates++;
			return;
		}

		id<MTLBuffer> buf = s_bufObjs[buf_id];
		if (!buf) {
			return;
		}
		if (s_buffers[buf_id].isRing) {
			size_t off = q1m_buffer_slot_offset(buf_id);
			memcpy((byte *)buf.contents + off, data, (size_t)size);
		}
		else {
			q1m_buf_blit_upload(g_q1m, buf, 0, data, (size_t)size, YES,
				(buf_id == r_buffer_aliasmodel_vertex_data) ? YES : NO);
		}
		g_q1m_counters.buffer_updates++;
	}
}

static void MTL_Buf_UpdateSection(r_buffer_id buf_id, ptrdiff_t offset, int size, const void *data)
{
	@autoreleasepool {
		if (buf_id <= r_buffer_none || buf_id >= r_buffer_count || !s_buffers[buf_id].valid || !data || size <= 0 || offset < 0) {
			return;
		}
		if ((size_t)offset + (size_t)size > s_buffers[buf_id].slotSize) {
			return;
		}

		id<MTLBuffer> buf = s_bufObjs[buf_id];
		if (!buf) {
			return;
		}
		if (s_buffers[buf_id].isRing) {
			size_t slotOff = q1m_buffer_slot_offset(buf_id);
			memcpy((byte *)buf.contents + slotOff + (size_t)offset, data, (size_t)size);
		}
		else {
			q1m_buf_blit_upload(g_q1m, buf, (size_t)offset, data, (size_t)size, YES, NO);
		}
		g_q1m_counters.buffer_updates++;
	}
}

static void MTL_Buf_Resize(r_buffer_id buf_id, int size, void *data)
{
	buffertype_t type;
	bufferusage_t usage;
	char name[64];

	if (buf_id <= r_buffer_none || buf_id >= r_buffer_count || !s_buffers[buf_id].valid || size <= 0) {
		return;
	}
	type = s_buffers[buf_id].type;
	usage = s_buffers[buf_id].usage;
	strlcpy(name, s_buffers[buf_id].name, sizeof(name));
	(void)MTL_Buf_Create(buf_id, type, name, size, data, usage);
	g_q1m_counters.buffer_updates++;
}

static void MTL_Buf_EnsureSize(r_buffer_id buf_id, int size)
{
	if (buf_id <= r_buffer_none || buf_id >= r_buffer_count || !s_buffers[buf_id].valid || size <= 0) {
		return;
	}
	if ((size_t)size > s_buffers[buf_id].slotSize) {
		MTL_Buf_Resize(buf_id, size, NULL);
	}
}

static qbool MTL_Buf_IsValid(r_buffer_id buf_id)
{
	if (buf_id <= r_buffer_none || buf_id >= r_buffer_count) {
		return false;
	}
	return s_buffers[buf_id].valid && s_bufObjs[buf_id] != nil;
}

static void MTL_Buf_SetElementArray(r_buffer_id buf_id)
{
	if (MTL_Buf_IsValid(buf_id)) {
		s_boundIndex = buf_id;
	}
	else {
		s_boundIndex = r_buffer_none;
	}
}

static void MTL_Buf_Shutdown(void)
{
	q1m_buffers_shutdown(g_q1m);
}

#ifdef WITH_RENDERING_TRACE
static void MTL_Buf_PrintState(FILE *debug_frame_out, int debug_frame_depth)
{
	(void)debug_frame_out;
	(void)debug_frame_depth;
}
#endif

void MTL_InitialiseBufferHandling(api_buffers_t *api)
{
	memset(api, 0, sizeof(*api));
	api->InitialiseState = MTL_Buf_InitialiseState;
	api->StartFrame = MTL_Buf_StartFrame;
	api->EndFrame = MTL_Buf_EndFrame;
	api->FrameReady = MTL_Buf_FrameReady;
	api->Size = MTL_Buf_Size;
	api->Create = MTL_Buf_Create;
	api->BufferOffset = MTL_Buf_BufferOffset;
	api->Bind = MTL_Buf_Bind;
	api->BindBase = MTL_Buf_BindBase;
	api->BindRange = MTL_Buf_BindRange;
	api->UnBind = MTL_Buf_UnBind;
	api->Update = MTL_Buf_Update;
	api->UpdateSection = MTL_Buf_UpdateSection;
	api->Resize = MTL_Buf_Resize;
	api->EnsureSize = MTL_Buf_EnsureSize;
	api->IsValid = MTL_Buf_IsValid;
	api->SetElementArray = MTL_Buf_SetElementArray;
	api->Shutdown = MTL_Buf_Shutdown;
#ifdef WITH_RENDERING_TRACE
	api->PrintState = MTL_Buf_PrintState;
#endif
	api->supported = true;
}
