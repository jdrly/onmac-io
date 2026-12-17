// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ql-on-mac / q4-metal contributors

#ifndef __Q4M_SCHED_H__
#define __Q4M_SCHED_H__

#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#include "q4m_cmd.h"

#define Q4M_SCHED_MAX_TEXTURES 4096u
#define Q4M_SCHED_BITSET_WORDS (Q4M_SCHED_MAX_TEXTURES / 64u)

typedef struct {
	bool     skip_encoder;
	bool     merge_with_prev;
	bool     keep_encoder_open;
	bool     apply_inplace_gamma;
	bool     store_color;
	bool     store_msaa_color;
	bool     load_depth_dontcare;
	bool     store_depth;
	bool     store_msaa_depth;
	bool     load_stencil_dontcare;
	bool     store_stencil;
	uint32_t group_head;
} q4m_seg_plan_t;

typedef struct {
	uint64_t w[ Q4M_SCHED_BITSET_WORDS ];
} q4m_tex_bitset_t;

typedef struct {
	q4m_tex_bitset_t reads;
	q4m_tex_bitset_t writes;
	bool             is_default;
	bool             has_uploads;
	bool             has_untracked_tex;
} q4m_seg_rw_t;

static inline void q4m_bitset_set( q4m_tex_bitset_t *bs, bool *untracked, uint32_t handle ) {
	if ( handle == 0u ) {
		return;
	}
	if ( handle < Q4M_SCHED_MAX_TEXTURES ) {
		bs->w[ handle >> 6 ] |= ( 1ull << ( handle & 63u ) );
	} else if ( untracked != NULL ) {
		*untracked = true;
	}
}

static inline bool q4m_bitset_intersects( const q4m_tex_bitset_t *a, const q4m_tex_bitset_t *b ) {
	uint64_t acc = 0ull;
	for ( uint32_t i = 0u; i < Q4M_SCHED_BITSET_WORDS; ++i ) {
		acc |= ( a->w[ i ] & b->w[ i ] );
	}
	return acc != 0ull;
}

static inline bool q4m_seg_rw_depends( const q4m_seg_rw_t *earlier, const q4m_seg_rw_t *later ) {
	if ( ( earlier->is_default && later->is_default )
			|| earlier->has_untracked_tex
			|| later->has_untracked_tex ) {
		return true;
	}
	return q4m_bitset_intersects( &earlier->writes, &later->reads )
		|| q4m_bitset_intersects( &earlier->reads, &later->writes )
		|| q4m_bitset_intersects( &earlier->writes, &later->writes );
}

static inline bool q4m_default_segs_mergeable( const q4m_cmd_list_t *list, const q4m_seg_rw_t *rw,
                                               uint32_t prevIdx, uint32_t nextIdx ) {
	const q4m_segment_t &prevSeg = list->segments[ prevIdx ];
	const q4m_segment_t &nextSeg = list->segments[ nextIdx ];
	return rw[ prevIdx ].is_default
		&& rw[ nextIdx ].is_default
		&& prevSeg.copy_count == 0u
		&& nextSeg.clear_mask == 0u
		&& !rw[ nextIdx ].has_uploads
		&& prevSeg.samples == nextSeg.samples
		&& prevSeg.width == nextSeg.width
		&& prevSeg.height == nextSeg.height
		&& prevSeg.depth_persistent >= nextSeg.depth_persistent;
}

static inline bool q4m_needs_encoder( const q4m_segment_t &seg ) {
	return seg.has_draws || seg.clear_mask || seg.resolve_color || seg.resolve_depth;
}

static inline void q4m_schedule_segments( const q4m_cmd_list_t *list, uint32_t *outOrder, q4m_seg_plan_t *outPlans, unsigned *blocked = nullptr ) {
	const uint32_t n = ( list != NULL ) ? list->seg_count : 0u;
	if ( n == 0u || outOrder == NULL || outPlans == NULL ) {
		return;
	}

	q4m_seg_rw_t *rw = static_cast<q4m_seg_rw_t *>( calloc( n, sizeof( q4m_seg_rw_t ) ) );
	if ( rw == NULL ) {
		for ( uint32_t s = 0u; s < n; ++s ) {
			outOrder[ s ] = s;
			memset( &outPlans[ s ], 0, sizeof( outPlans[ s ] ) );
			outPlans[ s ].skip_encoder = !q4m_needs_encoder( list->segments[ s ] );
			outPlans[ s ].store_color = true;
			outPlans[ s ].store_msaa_color = true;
			outPlans[ s ].store_depth = true;
			outPlans[ s ].store_msaa_depth = true;
			outPlans[ s ].store_stencil = true;
			outPlans[ s ].group_head = s;
		}
		return;
	}

	for ( uint32_t ui = 0u; ui < list->upload_count; ++ui ) {
		const q4m_cmd_t &u = list->uploads[ ui ];
		const uint32_t si = u.u.upload.seg_index;
		if ( si < n ) {
			rw[ si ].has_uploads = true;
			q4m_bitset_set( &rw[ si ].writes, &rw[ si ].has_untracked_tex, u.u.upload.image_handle );
		}
	}

	for ( uint32_t s = 0u; s < n; ++s ) {
		const q4m_segment_t &seg = list->segments[ s ];
		const bool isDefault = ( seg.color_handle == 0u && seg.depth_handle == 0u );
		rw[ s ].is_default = isDefault;
		const bool noop = ( !q4m_needs_encoder( seg ) && seg.copy_count == 0u && !rw[ s ].has_uploads );
		if ( noop ) {
			continue;
		}

		if ( !isDefault ) {
			if ( seg.resolve_color ) q4m_bitset_set( &rw[ s ].writes, &rw[ s ].has_untracked_tex, seg.resolve_color );
			if ( seg.resolve_depth ) q4m_bitset_set( &rw[ s ].writes, &rw[ s ].has_untracked_tex, seg.resolve_depth );
			const bool clearColor = ( seg.clear_mask & Q4M_CLEAR_COLOR ) != 0u;
			const bool clearDS = ( seg.clear_mask & ( Q4M_CLEAR_DEPTH | Q4M_CLEAR_STENCIL ) ) != 0u;
			if ( seg.color_handle != 0u ) {
				q4m_bitset_set( &rw[ s ].writes, &rw[ s ].has_untracked_tex, seg.color_handle );
				if ( !clearColor ) {
					q4m_bitset_set( &rw[ s ].reads, &rw[ s ].has_untracked_tex, seg.color_handle );
				}
			}
			const uint32_t cc = seg.color_count <= Q4M_MAX_COLOR_ATTACHMENTS ? seg.color_count : Q4M_MAX_COLOR_ATTACHMENTS;
			for ( uint32_t ci = 0u; ci < cc; ++ci ) {
				const uint32_t ch = seg.color_handles[ ci ];
				if ( ch != 0u ) {
					q4m_bitset_set( &rw[ s ].writes, &rw[ s ].has_untracked_tex, ch );
					if ( !clearColor ) {
						q4m_bitset_set( &rw[ s ].reads, &rw[ s ].has_untracked_tex, ch );
					}
				}
			}
			if ( seg.depth_handle != 0u ) {
				q4m_bitset_set( &rw[ s ].writes, &rw[ s ].has_untracked_tex, seg.depth_handle );
				if ( !clearDS ) {
					q4m_bitset_set( &rw[ s ].reads, &rw[ s ].has_untracked_tex, seg.depth_handle );
				}
			}
		}

		const uint32_t copyCount = seg.copy_count <= Q4M_MAX_SEG_COPIES ? seg.copy_count : Q4M_MAX_SEG_COPIES;
		for ( uint32_t ci = 0u; ci < copyCount; ++ci ) {
			const q4m_seg_copy_t &cp = seg.copies[ ci ];
			if ( cp.dst_handle != 0u ) {
				q4m_bitset_set( &rw[ s ].writes, &rw[ s ].has_untracked_tex, cp.dst_handle );
			}
			if ( !isDefault ) {
				if ( cp.is_depth ) {
					q4m_bitset_set( &rw[ s ].reads, &rw[ s ].has_untracked_tex, seg.depth_handle );
				} else {
					const uint32_t srcCh = ( seg.color_count > 0u && seg.color_handles[ 0 ] != 0u )
						? seg.color_handles[ 0 ] : seg.color_handle;
					q4m_bitset_set( &rw[ s ].reads, &rw[ s ].has_untracked_tex, srcCh );
				}
			}
		}

		const uint32_t endIdx = seg.cmd_first + seg.cmd_count;
		for ( uint32_t ci = seg.cmd_first; ci < endIdx && ci < list->cmd_count; ++ci ) {
			const q4m_cmd_t &cmd = list->cmds[ ci ];
			if ( cmd.op != Q4M_CMD_DRAW_INDEXED && cmd.op != Q4M_CMD_DRAW_ARRAYS ) {
				continue;
			}
			for ( uint32_t t = 0u; t < 6u; ++t ) {
				q4m_bitset_set( &rw[ s ].reads, &rw[ s ].has_untracked_tex, cmd.u.draw.tex[ t ] );
			}
		}
	}

	uint32_t len = 0u;
	for ( uint32_t s = 0u; s < n; ++s ) {
		if ( rw[ s ].is_default ) {
			outOrder[ len++ ] = s;
			continue;
		}
		uint32_t minPos = 0u;
		for ( uint32_t k = len; k > 0u; --k ) {
			if ( q4m_seg_rw_depends( &rw[ outOrder[ k - 1u ] ], &rw[ s ] ) ) {
				if ( blocked ) ++*blocked;
				minPos = k;
				break;
			}
		}
		uint32_t insertPos = len;
		for ( uint32_t k = len; k > minPos; --k ) {
			const uint32_t idx = k - 1u;
			if ( !rw[ outOrder[ idx ] ].is_default ) {
				continue;
			}
			if ( idx > 0u && q4m_default_segs_mergeable( list, rw, outOrder[ idx - 1u ], outOrder[ idx ] ) ) {
				continue;
			}
			insertPos = idx;
			break;
		}
		for ( uint32_t k = len; k > insertPos; --k ) {
			outOrder[ k ] = outOrder[ k - 1u ];
		}
		outOrder[ insertPos ] = s;
		len++;
	}

	const uint32_t kNoHead = 0xffffffffu;
	uint32_t openHead = kNoHead;
	uint32_t openTail = kNoHead;
	for ( uint32_t pos = 0u; pos < n; ++pos ) {
		const uint32_t segIdx = outOrder[ pos ];
		const q4m_segment_t &seg = list->segments[ segIdx ];
		q4m_seg_plan_t &pl = outPlans[ pos ];
		memset( &pl, 0, sizeof( pl ) );
		pl.skip_encoder = !q4m_needs_encoder( seg );
		pl.store_color = true;
		pl.store_msaa_color = true;
		pl.store_depth = true;
		pl.store_msaa_depth = true;
		pl.store_stencil = true;
		pl.group_head = pos;

		if ( pl.skip_encoder ) {
			if ( seg.copy_count != 0u || rw[ segIdx ].has_uploads ) {
				openHead = kNoHead;
				openTail = kNoHead;
			}
			continue;
		}

		bool canMerge = false;
		if ( openHead != kNoHead && rw[ segIdx ].is_default && seg.clear_mask == 0u && !rw[ segIdx ].has_uploads ) {
			const q4m_segment_t &headSeg = list->segments[ outOrder[ openHead ] ];
			const q4m_segment_t &tailSeg = list->segments[ outOrder[ openTail ] ];
			if ( tailSeg.copy_count == 0u
					&& headSeg.samples == seg.samples
					&& headSeg.width == seg.width
					&& headSeg.height == seg.height
					&& headSeg.depth_persistent >= seg.depth_persistent ) {
				canMerge = true;
			}
		}

		if ( canMerge ) {
			pl.merge_with_prev = true;
			pl.group_head = openHead;
			outPlans[ openTail ].keep_encoder_open = true;
			openTail = pos;
			if ( seg.copy_count != 0u ) {
				openHead = kNoHead;
				openTail = kNoHead;
			}
		} else if ( rw[ segIdx ].is_default && seg.copy_count == 0u ) {
			openHead = pos;
			openTail = pos;
		} else {
			openHead = kNoHead;
			openTail = kNoHead;
		}
	}

	free( rw );
}

#endif /* !__Q4M_SCHED_H__ */
