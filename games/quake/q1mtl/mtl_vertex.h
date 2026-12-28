/*
 * mtl_vertex.h - Vertex layouts shared by the q1mtl pipeline cache and q1mtlshadercheck.
 * License: GPL-2.0-or-later
 */

#ifndef Q1MTL_VERTEX_H
#define Q1MTL_VERTEX_H

#import <Metal/Metal.h>

#include <stddef.h>

#include "q1mtl_shared.h"

typedef struct {
	MTLVertexFormat format;
	NSUInteger      offset;
} q1m_vertex_attribute_t;

static const q1m_vertex_attribute_t q1m_world_attributes[] = {
	{ MTLVertexFormatFloat3, offsetof(Q1M_WorldVert, position) },
	{ MTLVertexFormatFloat3, offsetof(Q1M_WorldVert, material_coords) },
	{ MTLVertexFormatFloat3, offsetof(Q1M_WorldVert, lightmap_coords) },
	{ MTLVertexFormatFloat2, offsetof(Q1M_WorldVert, detail_coords) },
	{ MTLVertexFormatFloat3, offsetof(Q1M_WorldVert, flatcolor) },
	{ MTLVertexFormatInt,    offsetof(Q1M_WorldVert, surface_num) },
	{ MTLVertexFormatInt,    offsetof(Q1M_WorldVert, flags) }
};

static const q1m_vertex_attribute_t q1m_alias_attributes[] = {
	{ MTLVertexFormatFloat3, offsetof(Q1M_AliasModelVert, position) },
	{ MTLVertexFormatFloat2, offsetof(Q1M_AliasModelVert, texture_coords) },
	{ MTLVertexFormatFloat3, offsetof(Q1M_AliasModelVert, normal) },
	{ MTLVertexFormatFloat3, offsetof(Q1M_AliasModelVert, direction) },
	{ MTLVertexFormatUInt,   offsetof(Q1M_AliasModelVert, flags) }
};

static const q1m_vertex_attribute_t q1m_sprite_attributes[] = {
	{ MTLVertexFormatFloat3,           offsetof(Q1M_SpriteVert, position) },
	{ MTLVertexFormatFloat3,           offsetof(Q1M_SpriteVert, tex) },
	{ MTLVertexFormatUChar4Normalized, offsetof(Q1M_SpriteVert, color) }
};

static const q1m_vertex_attribute_t q1m_hud_image_attributes[] = {
	{ MTLVertexFormatFloat2,           offsetof(Q1M_HudImageVert, pos) },
	{ MTLVertexFormatFloat2,           offsetof(Q1M_HudImageVert, tex) },
	{ MTLVertexFormatUChar4Normalized, offsetof(Q1M_HudImageVert, colour) },
	{ MTLVertexFormatInt,              offsetof(Q1M_HudImageVert, flags) }
};

static const q1m_vertex_attribute_t q1m_hud_circle_attributes[] = {
	{ MTLVertexFormatFloat2, 0 }
};

static const q1m_vertex_attribute_t q1m_post_attributes[] = {
	{ MTLVertexFormatFloat2, offsetof(Q1M_PostVert, pos) },
	{ MTLVertexFormatFloat2, offsetof(Q1M_PostVert, tex) }
};

static inline MTLVertexDescriptor *q1m_make_vertex_descriptor(
	const q1m_vertex_attribute_t *attributes, size_t count, size_t stride)
{
	MTLVertexDescriptor *vd = [MTLVertexDescriptor vertexDescriptor];

	for (size_t i = 0; i < count; i++) {
		vd.attributes[i].format = attributes[i].format;
		vd.attributes[i].offset = attributes[i].offset;
		vd.attributes[i].bufferIndex = Q1M_BUF_VERTEX;
	}
	vd.layouts[Q1M_BUF_VERTEX].stride = stride;
	vd.layouts[Q1M_BUF_VERTEX].stepFunction = MTLVertexStepFunctionPerVertex;
	vd.layouts[Q1M_BUF_VERTEX].stepRate = 1;
	return vd;
}

#define Q1M_VERTEX_DESCRIPTOR(attributes, type) \
	q1m_make_vertex_descriptor(attributes, sizeof(attributes) / sizeof((attributes)[0]), sizeof(type))

#endif
