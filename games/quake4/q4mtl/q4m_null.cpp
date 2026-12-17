// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ql-on-mac / q4-metal contributors

#ifdef OPENQ4_RENDERER_MTL_MODULE

#include "../../idlib/precompiled.h"

#include "../tr_local.h"
#include "q4m_backend.h"
#include "q4m_cmd.h"
#include "q4m_variants.h"

#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <ctime>
#include <vector>

struct q4mNullImage_t {
	bool             allocated;
	q4m_image_desc_t desc;
	uint64_t         uploadedBytes;
};

struct q4mNullState_t {
	bool                 initialized;
	int                  width;
	int                  height;
	int                  samples;
	uint64_t             frames;
	uint64_t             views2d;
	uint64_t             views3d;
	uint64_t             surfs;
	uint64_t             draws2d;
	uint64_t             drawsDepth;
	uint64_t             drawsShadow;
	uint64_t             drawsShadowZFail;
	uint64_t             drawsInteraction;
	uint64_t             drawsAmbient;
	uint64_t             drawsFog;
	uint64_t             drawsBlendlight;
	uint64_t             drawsSoftParticle;
	uint64_t             drawsMaterial;
	uint64_t             drawsPostScale;
	uint64_t             drawsPlayerVis;
	uint64_t             unknownBlends;
	uint64_t             gammaTileDraws;
	uint64_t             gammaFallbackDraws;
	uint64_t             drawsDebug;
	uint64_t             copiesColor;
	uint64_t             copiesDepth;
	uint64_t             subviews;
	uint64_t             depthPersistentViews;
	uint64_t             depthMemorylessViews;
	uint64_t             staticGeoHits;
	uint64_t             staticGeoMisses;
	uint64_t             imagesAllocated;
	uint64_t             uploadBytes;
	uint64_t             hoistedUploads;
	uint64_t             ringHighWater;
	uint64_t             errors;
	bool                 shutdownLogged;
	std::vector<uint8_t> dynamicRing;
	size_t               dynamicCursor;
	std::vector<uint8_t> stagingRing;
	size_t               stagingCursor;
	bool                 staticBufs[4096];
	q4mNullImage_t       images[4096];
};

static q4mNullState_t q4m_null;
static uint64_t q4m_nullRestarts = 0;
static FILE *q4m_nullTraceFile = NULL;
static bool q4m_nullTraceOpened = false;
static bool q4m_nullTraceEverOpened = false;

static double Q4M_Null_MonotonicSeconds( void ) {
	struct timespec ts;
	if ( clock_gettime( CLOCK_MONOTONIC, &ts ) != 0 ) {
		return 0.0;
	}
	return static_cast<double>( ts.tv_sec ) + static_cast<double>( ts.tv_nsec ) * 1e-9;
}

static void Q4M_Null_TraceOpenIfNeeded( void ) {
	if ( q4m_nullTraceOpened ) {
		return;
	}
	q4m_nullTraceOpened = true;
	const char *path = std::getenv( "Q4M_FLIP_TRACE" );
	if ( path != NULL && path[0] != '\0' ) {
		const char *mode = q4m_nullTraceEverOpened ? "a" : "w";
		q4m_nullTraceFile = std::fopen( path, mode );
		if ( q4m_nullTraceFile != NULL ) {
			q4m_nullTraceEverOpened = true;
			std::setvbuf( q4m_nullTraceFile, NULL, _IOFBF, 1 << 20 );
		}
	}
}

static void Q4M_Null_TraceClose( void ) {
	if ( q4m_nullTraceFile != NULL ) {
		std::fflush( q4m_nullTraceFile );
		std::fclose( q4m_nullTraceFile );
		q4m_nullTraceFile = NULL;
	}
	q4m_nullTraceOpened = false;
}

static void Q4M_Null_EmitStats( void ) {
	if ( Q4M_StatsInterval() <= 0 && !Q4M_DebugEnabled() ) {
		return;
	}
	const uint64_t totalErrors = q4m_null.errors
		+ q4m_null.unknownBlends
		+ Q4M_Image_GetUnknownFormatCount()
		+ Q4M_Image_GetUploadMismatchCount();
	Q4M_LogPrintf(
		"q4m-null: frames=%llu views2d=%llu views3d=%llu surfs=%llu draws2d=%llu depth=%llu shadows=%llu shadows_zfail=%llu interactions=%llu ambient=%llu fog=%llu blend=%llu soft_particles=%llu materials=%llu post_scale=%llu player_vis=%llu gamma_tile=%llu gamma_fb=%llu prog_skip=%llu copy_color=%llu copy_depth=%llu subviews=%llu depth_persist=%llu depth_memless=%llu static_hits=%llu images=%llu bytes=%llu unknown_format=%llu upload_mismatch=%llu unknown_blends=%llu ring_hw=%llu restarts=%llu errors=%llu\n",
		static_cast<unsigned long long>( q4m_null.frames ),
		static_cast<unsigned long long>( q4m_null.views2d ),
		static_cast<unsigned long long>( q4m_null.views3d ),
		static_cast<unsigned long long>( q4m_null.surfs ),
		static_cast<unsigned long long>( q4m_null.draws2d ),
		static_cast<unsigned long long>( q4m_null.drawsDepth ),
		static_cast<unsigned long long>( q4m_null.drawsShadow ),
		static_cast<unsigned long long>( q4m_null.drawsShadowZFail ),
		static_cast<unsigned long long>( q4m_null.drawsInteraction ),
		static_cast<unsigned long long>( q4m_null.drawsAmbient ),
		static_cast<unsigned long long>( q4m_null.drawsFog ),
		static_cast<unsigned long long>( q4m_null.drawsBlendlight ),
		static_cast<unsigned long long>( q4m_null.drawsSoftParticle ),
		static_cast<unsigned long long>( q4m_null.drawsMaterial ),
		static_cast<unsigned long long>( q4m_null.drawsPostScale ),
		static_cast<unsigned long long>( q4m_null.drawsPlayerVis ),
		static_cast<unsigned long long>( q4m_null.gammaTileDraws ),
		static_cast<unsigned long long>( q4m_null.gammaFallbackDraws ),
		static_cast<unsigned long long>( Q4M_Programs_GetSkipCount() ),
		static_cast<unsigned long long>( q4m_null.copiesColor ),
		static_cast<unsigned long long>( q4m_null.copiesDepth ),
		static_cast<unsigned long long>( q4m_null.subviews ),
		static_cast<unsigned long long>( q4m_null.depthPersistentViews ),
		static_cast<unsigned long long>( q4m_null.depthMemorylessViews ),
		static_cast<unsigned long long>( q4m_null.staticGeoHits ),
		static_cast<unsigned long long>( q4m_null.imagesAllocated ),
		static_cast<unsigned long long>( q4m_null.uploadBytes ),
		static_cast<unsigned long long>( Q4M_Image_GetUnknownFormatCount() ),
		static_cast<unsigned long long>( Q4M_Image_GetUploadMismatchCount() ),
		static_cast<unsigned long long>( q4m_null.unknownBlends ),
		static_cast<unsigned long long>( q4m_null.ringHighWater ),
		static_cast<unsigned long long>( q4m_nullRestarts ),
		static_cast<unsigned long long>( totalErrors ) );
}

static int Q4M_Null_ClampSamples( int samples ) {
	if ( samples >= 4 ) return 4;
	if ( samples >= 2 ) return 2;
	return 1;
}

static bool Q4M_Null_ContainsLight( const std::vector<uint16_t> &vec, uint16_t lightId ) {
	for ( size_t i = 0; i < vec.size(); ++i ) {
		if ( vec[ i ] == lightId ) {
			return true;
		}
	}
	return false;
}

static bool Q4M_Null_IsBalancedWrapPair( uint32_t a, uint32_t b ) {
	return ( a == Q4M_STENCIL_INCREMENT_WRAP && b == Q4M_STENCIL_DECREMENT_WRAP )
		|| ( a == Q4M_STENCIL_DECREMENT_WRAP && b == Q4M_STENCIL_INCREMENT_WRAP );
}

static bool Q4M_Null_IsDepthPixFmt( q4m_pixfmt_t pf ) {
	return pf == Q4M_PIXFMT_DEPTH32F || pf == Q4M_PIXFMT_DEPTH32F_STENCIL8;
}

struct q4mNullViewCheck_t {
	uint16_t viewId;
	uint32_t segCount;
	bool     anyPersistent;
	bool     allPersistent;
	bool     requiresPersistent;
};

static q4mNullViewCheck_t *Q4M_Null_FindOrAddView( std::vector<q4mNullViewCheck_t> &views, uint16_t viewId ) {
	for ( size_t i = 0; i < views.size(); ++i ) {
		if ( views[ i ].viewId == viewId ) {
			return &views[ i ];
		}
	}
	q4mNullViewCheck_t v;
	v.viewId = viewId;
	v.segCount = 0u;
	v.anyPersistent = false;
	v.allPersistent = true;
	v.requiresPersistent = false;
	views.push_back( v );
	return &views.back();
}

static void Q4M_Null_ValidateCmdList( const q4m_cmd_list_t *list ) {
	if ( list == NULL ) {
		return;
	}
	q4m_null.views2d += list->views_2d;
	q4m_null.views3d += list->views_3d;
	q4m_null.surfs += list->surfs_seen;
	q4m_null.draws2d += list->draws_2d;
	q4m_null.drawsDepth += list->draws_depth;
	q4m_null.drawsShadow += list->draws_shadow;
	q4m_null.drawsInteraction += list->draws_interaction;
	q4m_null.drawsAmbient += list->draws_ambient;
	q4m_null.drawsFog += list->draws_fog;
	q4m_null.drawsBlendlight += list->draws_blendlight;
	q4m_null.drawsSoftParticle += list->draws_soft_particle;
	q4m_null.drawsMaterial += list->draws_material;
	q4m_null.drawsPostScale += list->draws_post_scale;
	q4m_null.drawsPlayerVis += list->draws_player_vis;
	q4m_null.unknownBlends += list->unknown_blends;
	q4m_null.drawsDebug += list->draws_debug;
	q4m_null.copiesColor += list->copies_color;
	q4m_null.copiesDepth += list->copies_depth;
	q4m_null.subviews += list->subviews;
	q4m_null.depthPersistentViews += list->depth_persistent_views;
	q4m_null.depthMemorylessViews += list->depth_memoryless_views;
	q4m_null.staticGeoHits += list->static_geo_hits;
	q4m_null.staticGeoMisses += list->static_geo_misses;
	q4m_null.hoistedUploads += list->hoisted_uploads;
	q4m_null.errors += list->validation_errors;

	for ( uint32_t i = 0u; i < list->upload_count; ++i ) {
		const q4m_cmd_t &u = list->uploads[ i ];
		if ( u.op != Q4M_CMD_UPLOAD_TEX ) {
			q4m_null.errors++;
			continue;
		}
		if ( u.u.upload.image_handle == 0u || u.u.upload.image_handle >= 4096u
				|| !q4m_null.images[ u.u.upload.image_handle ].allocated ) {
			q4m_null.errors++;
		}
		if ( u.u.upload.total_bytes == 0u || u.u.upload.staging_offset + u.u.upload.total_bytes > q4m_null.stagingRing.size() ) {
			q4m_null.errors++;
		}
	}

	std::vector<uint16_t> clearLightsInSeg;
	std::vector<uint16_t> shadowLightsInSeg;
	std::vector<q4mNullViewCheck_t> viewChecks;
	clearLightsInSeg.reserve( 32 );
	shadowLightsInSeg.reserve( 32 );
	viewChecks.reserve( 16 );
	const bool memlessGlobal = Q4M_MemorylessDepthEnabled();

	for ( uint32_t s = 0u; s < list->seg_count; ++s ) {
		const q4m_segment_t &seg = list->segments[ s ];
		if ( seg.cmd_first > list->cmd_count || seg.cmd_count > list->cmd_count - seg.cmd_first ) {
			q4m_null.errors++;
			continue;
		}
		if ( seg.color_count > Q4M_MAX_COLOR_ATTACHMENTS ) {
			q4m_null.errors++;
		} else {
			for ( uint8_t ci = 0u; ci < seg.color_count; ++ci ) {
				const uint32_t ch = seg.color_handles[ ci ];
				if ( ch == 0u || ch >= 4096u || !q4m_null.images[ ch ].allocated ) {
					q4m_null.errors++;
				} else if ( q4m_null.images[ ch ].desc.width != seg.width
						|| q4m_null.images[ ch ].desc.height != seg.height ) {
					q4m_null.errors++;
				}
			}
		}
		if ( seg.depth_handle != 0u ) {
			if ( seg.depth_handle >= 4096u || !q4m_null.images[ seg.depth_handle ].allocated ) {
				q4m_null.errors++;
			} else {
				const q4m_image_desc_t &dd = q4m_null.images[ seg.depth_handle ].desc;
				if ( !Q4M_Null_IsDepthPixFmt( dd.pixel_format )
						|| dd.width != seg.width || dd.height != seg.height ) {
					q4m_null.errors++;
				}
			}
		}

		q4mNullViewCheck_t *vc = NULL;
		if ( seg.view_id != 0u ) {
			vc = Q4M_Null_FindOrAddView( viewChecks, seg.view_id );
			vc->segCount++;
			if ( seg.depth_persistent != 0u ) {
				vc->anyPersistent = true;
			} else {
				vc->allPersistent = false;
			}
			if ( vc->segCount > 1u || seg.view_flags != 0u || seg.copy_count != 0u
					|| seg.depth_handle != 0u || !memlessGlobal ) {
				vc->requiresPersistent = true;
			}
		}

		if ( seg.copy_count > Q4M_MAX_SEG_COPIES ) {
			q4m_null.errors++;
		} else {
			for ( uint8_t ci = 0u; ci < seg.copy_count; ++ci ) {
				const q4m_seg_copy_t &cp = seg.copies[ ci ];
				if ( cp.dst_handle == 0u || cp.dst_handle >= 4096u
						|| !q4m_null.images[ cp.dst_handle ].allocated ) {
					q4m_null.errors++;
				} else if ( cp.src_x < 0 || cp.src_y < 0 || cp.dst_x < 0 || cp.dst_y < 0
						|| cp.width <= 0 || cp.height <= 0
						|| static_cast<uint32_t>( cp.src_x + cp.width ) > seg.width
						|| static_cast<uint32_t>( cp.src_y + cp.height ) > seg.height ) {
					q4m_null.errors++;
				} else {
					const q4m_image_desc_t &dstDesc = q4m_null.images[ cp.dst_handle ].desc;
					if ( static_cast<uint32_t>( cp.dst_x + cp.width ) > dstDesc.width
							|| static_cast<uint32_t>( cp.dst_y + cp.height ) > dstDesc.height ) {
						q4m_null.errors++;
					}
					if ( cp.is_depth != 0u ) {
						if ( seg.has_depth == 0u || seg.depth_persistent == 0u || cp.cube_face != -1
								|| !Q4M_Null_IsDepthPixFmt( dstDesc.pixel_format ) ) {
							q4m_null.errors++;
						}
						if ( seg.depth_handle != 0u && cp.dst_handle == seg.depth_handle ) {
							q4m_null.errors++;
						}
					} else {
						if ( seg.color_handle != 0u && cp.dst_handle == seg.color_handle ) {
							q4m_null.errors++;
						}
						const q4m_pixfmt_t srcFmt = ( seg.color_handle == 0u )
							? Q4M_PIXFMT_BGRA8
							: q4m_null.images[ seg.color_handle ].desc.pixel_format;
						if ( dstDesc.pixel_format != srcFmt ) {
							q4m_null.errors++;
						}
						if ( dstDesc.tex_type == Q4M_TEXTYPE_CUBE ) {
							if ( cp.cube_face < 0 || cp.cube_face >= 6 ) {
								q4m_null.errors++;
							}
						} else if ( cp.cube_face != -1 ) {
							q4m_null.errors++;
						}
					}
				}
			}
		}

		clearLightsInSeg.clear();
		shadowLightsInSeg.clear();

		const uint32_t endIdx = seg.cmd_first + seg.cmd_count;
		for ( uint32_t i = seg.cmd_first; i < endIdx; ++i ) {
			const q4m_cmd_t &c = list->cmds[ i ];
			if ( c.op == Q4M_CMD_DEPTH_BIAS ) {
				if ( c.u.depth_bias.depth_bias != c.u.depth_bias.depth_bias
						|| c.u.depth_bias.slope_scale != c.u.depth_bias.slope_scale ) {
					q4m_null.errors++;
				}
				continue;
			}
			if ( c.op != Q4M_CMD_DRAW_INDEXED && c.op != Q4M_CMD_DRAW_ARRAYS ) {
				continue;
			}
			if ( seg.color_count > 1u ) {
				q4m_null.errors++;
			}
			const q4m_pso_key_t key = q4m_pso_key_unpack( c.pso_key );
			if ( !q4m_variants_contains_any( key ) ) {
				q4m_null.errors++;
			}
			if ( c.prim == Q4M_PRIM_TRIANGLES && c.u.draw.count < 3u ) {
				q4m_null.errors++;
			}
			for ( int t = 0; t < 6; ++t ) {
				const uint32_t th = c.u.draw.tex[ t ];
				if ( th != 0u ) {
					if ( th >= 4096u || !q4m_null.images[ th ].allocated ) {
						q4m_null.errors++;
					} else if ( vc != NULL && Q4M_Null_IsDepthPixFmt( q4m_null.images[ th ].desc.pixel_format ) ) {
						vc->requiresPersistent = true;
					}
				}
			}
			if ( c.u.draw.ubo_draw_offset == Q4M_OFFSET_NONE
					|| c.u.draw.ubo_draw_offset + sizeof( Q4MDraw ) > q4m_null.dynamicRing.size() ) {
				q4m_null.errors++;
			}
			if ( ( c.flags & Q4M_DRAW_FLAG_UBO_INTERACTION ) != 0u ) {
				if ( c.u.draw.ubo_stage_offset == Q4M_OFFSET_NONE
						|| c.u.draw.ubo_stage_offset + sizeof( Q4MInteraction ) > q4m_null.dynamicRing.size() ) {
					q4m_null.errors++;
				}
			} else if ( ( c.flags & Q4M_DRAW_FLAG_UBO_STAGE ) != 0u ) {
				if ( c.u.draw.ubo_stage_offset == Q4M_OFFSET_NONE
						|| c.u.draw.ubo_stage_offset + sizeof( Q4MStage ) > q4m_null.dynamicRing.size() ) {
					q4m_null.errors++;
				}
			}
			if ( ( c.flags & Q4M_DRAW_FLAG_VB_STATIC ) != 0u ) {
				if ( c.u.draw.vb_offset == 0u || c.u.draw.vb_offset >= 4096u
						|| !q4m_null.staticBufs[ c.u.draw.vb_offset ] ) {
					q4m_null.errors++;
				}
			}
			if ( ( c.flags & Q4M_DRAW_FLAG_IB_STATIC ) != 0u ) {
				if ( c.op != Q4M_CMD_DRAW_INDEXED
						|| c.u.draw.ib_offset == 0u || c.u.draw.ib_offset >= 4096u
						|| !q4m_null.staticBufs[ c.u.draw.ib_offset ] ) {
					q4m_null.errors++;
				}
			}

			const q4m_dss_key_t dss = q4m_dss_key_unpack( c.dss_key );
			if ( c.u.draw.pass_tag == Q4M_PASS_STENCIL_CLEAR ) {
				if ( key.colorMask != 0u || dss.stencilTest == 0u || dss.stencilPass != Q4M_STENCIL_REPLACE ) {
					q4m_null.errors++;
				}
				if ( c.u.draw.light_id != 0u && !Q4M_Null_ContainsLight( clearLightsInSeg, c.u.draw.light_id ) ) {
					clearLightsInSeg.push_back( c.u.draw.light_id );
				}
			} else if ( c.u.draw.pass_tag == Q4M_PASS_SHADOW_VOL ) {
				const bool balancedZPass = Q4M_Null_IsBalancedWrapPair( dss.stencilPass, dss.backStencilPass );
				const bool balancedZFail = Q4M_Null_IsBalancedWrapPair( dss.stencilDepthFail, dss.backStencilDepthFail );
				if ( balancedZFail ) {
					q4m_null.drawsShadowZFail++;
				}
				if ( key.colorMask != 0u || dss.depthWrite != 0u || dss.stencilTest == 0u
						|| dss.twoSidedStencil == 0u || !Q4M_RASTER_DEPTH_CLAMP( c.raster )
						|| ( !balancedZPass && !balancedZFail ) ) {
					q4m_null.errors++;
				}
				if ( c.u.draw.light_id == 0u || !Q4M_Null_ContainsLight( clearLightsInSeg, c.u.draw.light_id ) ) {
					q4m_null.errors++;
				}
				if ( c.u.draw.light_id != 0u && !Q4M_Null_ContainsLight( shadowLightsInSeg, c.u.draw.light_id ) ) {
					shadowLightsInSeg.push_back( c.u.draw.light_id );
				}
			} else if ( c.u.draw.pass_tag == Q4M_PASS_INTERACTION ) {
				if ( ( c.flags & Q4M_DRAW_FLAG_UBO_INTERACTION ) == 0u ) {
					q4m_null.errors++;
				}
				for ( int t = 0; t < 6; ++t ) {
					const uint32_t th = c.u.draw.tex[ t ];
					if ( th == 0u || th >= 4096u || !q4m_null.images[ th ].allocated ) {
						q4m_null.errors++;
					}
				}
				if ( dss.stencilTest != 0u ) {
					if ( c.u.draw.light_id == 0u
							|| !Q4M_Null_ContainsLight( shadowLightsInSeg, c.u.draw.light_id )
							|| dss.stencilFunc != Q4M_CMP_GREATER_EQUAL
							|| c.u.draw.stencil_ref != 128u
							|| dss.stencilFail != Q4M_STENCIL_KEEP
							|| dss.stencilDepthFail != Q4M_STENCIL_KEEP
							|| dss.stencilPass != Q4M_STENCIL_KEEP ) {
						q4m_null.errors++;
					}
				}
			} else if ( c.u.draw.pass_tag == Q4M_PASS_FOG ) {
				if ( key.vs != Q4M_VS_FOG || key.fs != Q4M_FS_FOG
						|| c.u.draw.tex[ 0 ] == 0u || c.u.draw.tex[ 1 ] == 0u
						|| dss.depthWrite != 0u || dss.stencilTest != 0u ) {
					q4m_null.errors++;
				}
			} else if ( c.u.draw.pass_tag == Q4M_PASS_BLENDLIGHT ) {
				if ( key.vs != Q4M_VS_BLENDLIGHT || key.fs != Q4M_FS_BLENDLIGHT
						|| ( c.flags & Q4M_DRAW_FLAG_UBO_STAGE ) == 0u
						|| c.u.draw.tex[ 0 ] == 0u || c.u.draw.tex[ 1 ] == 0u
						|| dss.depthWrite != 0u || dss.stencilTest != 0u ) {
					q4m_null.errors++;
				}
			} else if ( c.u.draw.pass_tag == Q4M_PASS_SOFT_PARTICLE ) {
				if ( key.vs != Q4M_VS_GUI || key.fs != Q4M_FS_SOFT_PARTICLE
						|| ( c.flags & Q4M_DRAW_FLAG_UBO_STAGE ) == 0u
						|| c.u.draw.tex[ 0 ] == 0u || c.u.draw.tex[ 1 ] == 0u
						|| seg.depth_persistent == 0u ) {
					q4m_null.errors++;
				} else if ( c.u.draw.tex[ 1 ] < 4096u
						&& !Q4M_Null_IsDepthPixFmt( q4m_null.images[ c.u.draw.tex[ 1 ] ].desc.pixel_format ) ) {
					q4m_null.errors++;
				}
				if ( vc != NULL ) {
					vc->requiresPersistent = true;
				}
			} else if ( c.u.draw.pass_tag == Q4M_PASS_MATERIAL ) {
				if ( q4m_pso_key_tier( key ) != Q4M_TIER_MATERIAL || c.u.draw.tex[ 0 ] == 0u ) {
					q4m_null.errors++;
				}
			} else if ( c.u.draw.pass_tag == Q4M_PASS_POST_SCALE ) {
				if ( key.vs != Q4M_VS_FULLSCREEN || key.fs != Q4M_FS_SCALE
						|| key.layout != Q4M_LAYOUT_NONE || c.u.draw.tex[ 0 ] == 0u ) {
					q4m_null.errors++;
				}
			} else if ( c.u.draw.pass_tag == Q4M_PASS_PLAYER_VIS ) {
				if ( key.layout != Q4M_LAYOUT_DRAWVERT || dss.depthWrite != 0u ) {
					q4m_null.errors++;
				}
				if ( key.vs == Q4M_VS_PLAYER_OUTLINE && key.fs == Q4M_FS_NONE ) {
					if ( key.colorMask != 0u || dss.stencilTest == 0u || dss.stencilPass != Q4M_STENCIL_REPLACE ) {
						q4m_null.errors++;
					}
				} else if ( key.vs == Q4M_VS_PLAYER_OUTLINE && key.fs == Q4M_FS_PLAYER_OUTLINE ) {
					const bool okShell = ( key.blend == Q4M_BLEND_ALPHA && dss.stencilTest != 0u
							&& dss.stencilFunc == Q4M_CMP_NOT_EQUAL && dss.stencilPass == Q4M_STENCIL_REPLACE
							&& ( dss.depthFunc == Q4M_CMP_LESS || dss.depthFunc == Q4M_CMP_ALWAYS ) );
					if ( key.colorMask != 0xFu || !okShell ) {
						q4m_null.errors++;
					}
				} else if ( key.vs == Q4M_VS_PLAYER_BRIGHTSKIN && key.fs == Q4M_FS_PLAYER_BRIGHTSKIN ) {
					if ( key.colorMask != 0xFu || key.blend != Q4M_BLEND_ALPHA
							|| ( c.flags & Q4M_DRAW_FLAG_UBO_STAGE ) == 0u
							|| c.u.draw.tex[ 0 ] == 0u || c.u.draw.tex[ 1 ] == 0u
							|| dss.stencilTest != 0u
							|| dss.depthTest == 0u || dss.depthFunc != Q4M_CMP_LESS_EQUAL ) {
						q4m_null.errors++;
					}
				} else if ( key.vs == Q4M_VS_PLAYER_RIMLIGHT && key.fs == Q4M_FS_PLAYER_RIMLIGHT ) {
					if ( key.colorMask != 0xFu || key.blend != Q4M_BLEND_ADD
							|| ( c.flags & Q4M_DRAW_FLAG_UBO_STAGE ) == 0u || dss.stencilTest != 0u
							|| dss.depthTest == 0u || dss.depthFunc != Q4M_CMP_LESS_EQUAL ) {
						q4m_null.errors++;
					}
				} else {
					q4m_null.errors++;
				}
			}
		}
	}

	for ( size_t i = 0; i < viewChecks.size(); ++i ) {
		const q4mNullViewCheck_t &vc = viewChecks[ i ];
		if ( vc.requiresPersistent && !vc.allPersistent ) {
			q4m_null.errors++;
		}
		if ( vc.anyPersistent && !vc.allPersistent ) {
			q4m_null.errors++;
		}
	}
}

bool Q4M_Backend_SelfTest( char *outSummary, int summaryLength ) {
	if ( outSummary != NULL && summaryLength > 0 ) {
		idStr::Copynz( outSummary, "null backend", summaryLength );
	}
	return true;
}

bool Q4M_Backend_FillCatalog( char *outId, int idSize, char *outName, int nameSize ) {
	if ( outId != NULL && idSize > 0 ) {
		idStr::Copynz( outId, "q4m-null", idSize );
	}
	if ( outName != NULL && nameSize > 0 ) {
		idStr::Copynz( outName, "q4m null backend", nameSize );
	}
	return true;
}

bool Q4M_Backend_Init( void *rawMetalLayer, int width, int height, int samples, int ringMegs,
                       bool offscreen, char *outReason, int reasonLength ) {
	(void)rawMetalLayer;
	(void)offscreen;
	if ( outReason != NULL && reasonLength > 0 ) {
		outReason[0] = '\0';
	}
	q4m_null.initialized = true;
	q4m_null.width = width > 0 ? width : 1280;
	q4m_null.height = height > 0 ? height : 720;
	q4m_null.samples = Q4M_Null_ClampSamples( samples );
	q4m_null.frames = 0;
	q4m_null.views2d = 0;
	q4m_null.views3d = 0;
	q4m_null.surfs = 0;
	q4m_null.draws2d = 0;
	q4m_null.drawsDepth = 0;
	q4m_null.drawsShadow = 0;
	q4m_null.drawsShadowZFail = 0;
	q4m_null.drawsInteraction = 0;
	q4m_null.drawsAmbient = 0;
	q4m_null.drawsFog = 0;
	q4m_null.drawsBlendlight = 0;
	q4m_null.drawsSoftParticle = 0;
	q4m_null.drawsMaterial = 0;
	q4m_null.drawsPostScale = 0;
	q4m_null.drawsPlayerVis = 0;
	q4m_null.unknownBlends = 0;
	q4m_null.gammaTileDraws = 0;
	q4m_null.gammaFallbackDraws = 0;
	q4m_null.drawsDebug = 0;
	q4m_null.copiesColor = 0;
	q4m_null.copiesDepth = 0;
	q4m_null.subviews = 0;
	q4m_null.depthPersistentViews = 0;
	q4m_null.depthMemorylessViews = 0;
	q4m_null.staticGeoHits = 0;
	q4m_null.staticGeoMisses = 0;
	q4m_null.imagesAllocated = 0;
	q4m_null.uploadBytes = 0;
	q4m_null.hoistedUploads = 0;
	q4m_null.ringHighWater = 0;
	q4m_null.errors = 0;
	q4m_null.shutdownLogged = false;
	const size_t ringBytes = static_cast<size_t>( ringMegs >= 4 ? ringMegs : 16 ) * 1024u * 1024u;
	q4m_null.dynamicRing.assign( ringBytes, 0u );
	q4m_null.dynamicCursor = 0u;
	q4m_null.stagingRing.assign( 16u * 1024u * 1024u, 0u );
	q4m_null.stagingCursor = 0u;
	std::memset( q4m_null.staticBufs, 0, sizeof( q4m_null.staticBufs ) );
	std::memset( q4m_null.images, 0, sizeof( q4m_null.images ) );
	Q4M_Null_TraceOpenIfNeeded();
	q4m_keylog_open_from_env();
	return true;
}

void Q4M_Backend_Shutdown( void ) {
	if ( !q4m_null.initialized ) {
		return;
	}
	if ( !q4m_null.shutdownLogged ) {
		q4m_null.shutdownLogged = true;
		Q4M_Null_EmitStats();
	}
	Q4M_Null_TraceClose();
	q4m_keylog_close();
	q4m_null.dynamicRing.clear();
	q4m_null.stagingRing.clear();
	std::memset( q4m_null.staticBufs, 0, sizeof( q4m_null.staticBufs ) );
	q4m_null.initialized = false;
}

void Q4M_Backend_Resize( int width, int height ) {
	if ( width > 0 ) q4m_null.width = width;
	if ( height > 0 ) q4m_null.height = height;
}

void Q4M_Backend_SetSamples( int samples ) {
	q4m_null.samples = Q4M_Null_ClampSamples( samples );
}

bool Q4M_Backend_PollTiming( q4m_gpu_sample_t * ) {
	return false;
}

bool Q4M_Backend_TestTiming( void ) {
	return !Q4M_GpuFrameTiming_Available();
}

int Q4M_Backend_GetSamples( void ) {
	return q4m_null.samples > 1 ? q4m_null.samples : 1;
}

void Q4M_Backend_WaitIdle( void ) {
}

void Q4M_Backend_RecordRestart( void ) {
	q4m_nullRestarts++;
}

bool Q4M_Backend_BeginFrame( int frameCount ) {
	(void)frameCount;
	if ( !q4m_null.initialized ) {
		return false;
	}
	q4m_null.dynamicCursor = 0u;
	q4m_null.stagingCursor = 0u;
	return true;
}

void *Q4M_Backend_AllocDynamic( size_t bytes, size_t alignment, uint32_t *outOffset ) {
	if ( !q4m_null.initialized || bytes == 0u ) {
		return NULL;
	}
	const size_t align = alignment > 0u ? alignment : 16u;
	const size_t off = ( q4m_null.dynamicCursor + ( align - 1u ) ) & ~( align - 1u );
	if ( off + bytes > q4m_null.dynamicRing.size() ) {
		const size_t needed = off + bytes;
		size_t newCap = q4m_null.dynamicRing.size() ? q4m_null.dynamicRing.size() : ( 16u * 1024u * 1024u );
		while ( newCap < needed && newCap < ( 128u * 1024u * 1024u ) ) {
			newCap <<= 1;
		}
		if ( newCap < needed ) {
			q4m_null.errors++;
			return NULL;
		}
		q4m_null.dynamicRing.resize( newCap, 0u );
	}
	q4m_null.dynamicCursor = off + bytes;
	if ( q4m_null.dynamicCursor > q4m_null.ringHighWater ) {
		q4m_null.ringHighWater = q4m_null.dynamicCursor;
	}
	if ( outOffset != NULL ) {
		*outOffset = static_cast<uint32_t>( off );
	}
	return q4m_null.dynamicRing.data() + off;
}

uint32_t Q4M_Backend_AllocStaticBuffer( const void *data, size_t bytes, bool isIndex ) {
	(void)data;
	(void)isIndex;
	if ( !q4m_null.initialized || bytes == 0u ) {
		return 0u;
	}
	for ( uint32_t i = 1u; i < 4096u; ++i ) {
		if ( !q4m_null.staticBufs[ i ] ) {
			q4m_null.staticBufs[ i ] = true;
			return i;
		}
	}
	return 0u;
}

void Q4M_Backend_FreeStaticBuffer( uint32_t handle ) {
	if ( handle > 0u && handle < 4096u ) {
		q4m_null.staticBufs[ handle ] = false;
	}
}

bool Q4M_Backend_ImageAlloc( unsigned int handle, const q4m_image_desc_t *desc ) {
	if ( handle == 0u || handle >= 4096u || desc == NULL ) {
		q4m_null.errors++;
		return false;
	}
	if ( desc->pixel_format == Q4M_PIXFMT_UNKNOWN || desc->pixel_format >= Q4M_PIXFMT_COUNT ) {
		q4m_null.errors++;
		return false;
	}
	q4m_null.images[ handle ].allocated = true;
	q4m_null.images[ handle ].desc = *desc;
	q4m_null.images[ handle ].uploadedBytes = 0u;
	q4m_null.imagesAllocated++;
	return true;
}

static bool Q4M_Null_ValidateUploadBytes( const q4mNullImage_t &img, const q4m_image_upload_t *u ) {
	if ( u == NULL || u->data == NULL || u->total_bytes == 0u ) {
		return false;
	}
	const uint32_t blk = img.desc.block_dim > 0u ? img.desc.block_dim : 1u;
	const uint32_t expectedRow = ( ( u->width + blk - 1u ) / blk ) * img.desc.bytes_per_block;
	const uint32_t expectedImg = expectedRow * ( ( u->height + blk - 1u ) / blk );
	return u->bytes_per_row == expectedRow && u->bytes_per_image == expectedImg && u->total_bytes == expectedImg;
}

bool Q4M_Backend_ImageUpload( unsigned int handle, const q4m_image_upload_t *upload ) {
	if ( handle == 0u || handle >= 4096u || !q4m_null.images[ handle ].allocated ) {
		q4m_null.errors++;
		return false;
	}
	if ( !Q4M_Null_ValidateUploadBytes( q4m_null.images[ handle ], upload ) ) {
		q4m_null.errors++;
		return false;
	}
	q4m_null.images[ handle ].uploadedBytes += upload->total_bytes;
	q4m_null.uploadBytes += upload->total_bytes;
	return true;
}

bool Q4M_Backend_ImageStageUpload( unsigned int handle, const q4m_image_upload_t *upload, uint32_t *outStagingOffset ) {
	if ( handle == 0u || handle >= 4096u || !q4m_null.images[ handle ].allocated ) {
		q4m_null.errors++;
		return false;
	}
	if ( !Q4M_Null_ValidateUploadBytes( q4m_null.images[ handle ], upload ) ) {
		q4m_null.errors++;
		return false;
	}
	const size_t off = ( q4m_null.stagingCursor + 15u ) & ~size_t(15);
	if ( off + upload->total_bytes > q4m_null.stagingRing.size() ) {
		size_t nextCap = q4m_null.stagingRing.size() * 2u;
		while ( nextCap < off + upload->total_bytes ) {
			nextCap <<= 1;
		}
		q4m_null.stagingRing.resize( nextCap, 0u );
	}
	std::memcpy( q4m_null.stagingRing.data() + off, upload->data, upload->total_bytes );
	q4m_null.stagingCursor = off + upload->total_bytes;
	if ( outStagingOffset != NULL ) {
		*outStagingOffset = static_cast<uint32_t>( off );
	}
	q4m_null.images[ handle ].uploadedBytes += upload->total_bytes;
	q4m_null.uploadBytes += upload->total_bytes;
	return true;
}

void Q4M_Backend_ImageSetSampler( unsigned int handle, const q4m_sampler_desc_t *sampler ) {
	if ( handle > 0u && handle < 4096u && q4m_null.images[ handle ].allocated && sampler != NULL ) {
		q4m_null.images[ handle ].desc.sampler = *sampler;
	}
}

void Q4M_Backend_ImagePurge( unsigned int handle ) {
	if ( handle > 0u && handle < 4096u ) {
		q4m_null.images[ handle ].allocated = false;
	}
}

bool Q4M_Backend_ImageReadPixelsRGBA8( unsigned int handle, int width, int height, bool flipY, void *outPixels ) {
	(void)flipY;
	if ( handle == 0u || handle >= 4096u || !q4m_null.images[ handle ].allocated
			|| width <= 0 || height <= 0 || outPixels == NULL ) {
		return false;
	}
	std::memset( outPixels, 0, static_cast<size_t>( width ) * static_cast<size_t>( height ) * 4u );
	return true;
}

bool Q4M_Backend_ImageReadLevelBytes( unsigned int handle, int level, int sliceCount,
                                      int width, int height, size_t expectedBytes, void *outBytes ) {
	(void)level; (void)sliceCount; (void)width; (void)height;
	if ( handle == 0u || handle >= 4096u || !q4m_null.images[ handle ].allocated
			|| expectedBytes == 0u || outBytes == NULL ) {
		return false;
	}
	std::memset( outBytes, 0, expectedBytes );
	return true;
}

void Q4M_Backend_FlushUploads( void ) {
}

void Q4M_Backend_WaitUploads( void ) {
}

void Q4M_Backend_EndFrame( const q4m_cmd_list_t *list, int swapInterval ) {
	Q4M_Null_ValidateCmdList( list );

	const double now = Q4M_Null_MonotonicSeconds();
	Q4M_Null_TraceOpenIfNeeded();
	if ( q4m_nullTraceFile != NULL ) {
		const double done = now + 0.0001;
		std::fprintf( q4m_nullTraceFile, "S %.6f %d 0\n", now, swapInterval > 0 ? 1 : 0 );
		std::fprintf( q4m_nullTraceFile, "F t %.6f %.6f %.6f 0.000000 0 0.000000\n", now, done, done );
	}

	const bool colorMapNeeded = list != NULL && list->color_map_apply
		&& ( std::fabs( list->color_map_brightness - 1.0f ) > 0.0001f
			|| std::fabs( list->color_map_gamma - 1.0f ) > 0.0001f
			|| std::fabs( ( list->color_map_overbright > 0.0f ? list->color_map_overbright : 1.0f ) - 1.0f ) > 0.0001f );
	if ( colorMapNeeded ) {
		bool useInplace = false;
		if ( Q4M_InplaceGammaEnabled() && list->seg_count > 0u ) {
			for ( uint32_t s = list->seg_count; s > 0u; --s ) {
				const q4m_segment_t &seg = list->segments[ s - 1u ];
				if ( seg.has_draws == 0u && seg.clear_mask == 0u ) {
					if ( seg.copy_count != 0u && seg.color_handle == 0u && seg.depth_handle == 0u ) {
						break;
					}
					continue;
				}
				if ( seg.color_handle == 0u && seg.depth_handle == 0u && seg.copy_count == 0u
						&& seg.samples <= 1u && seg.color_format == Q4M_COLOR_FMT_BGRA8 ) {
					useInplace = true;
				}
				break;
			}
		}
		q4m_pso_key_t postKey;
		std::memset( &postKey, 0, sizeof( postKey ) );
		postKey.vs          = Q4M_VS_FULLSCREEN;
		postKey.layout      = Q4M_LAYOUT_NONE;
		postKey.blend       = Q4M_BLEND_OPAQUE;
		postKey.colorMask   = 0xFu;
		postKey.colorFormat = Q4M_COLOR_FMT_BGRA8;
		postKey.samples     = 1u;
		if ( useInplace ) {
			postKey.fs          = Q4M_FS_COLORMAP_TILE;
			postKey.tileGamma   = 1u;
			postKey.depthFormat = Q4M_DEPTH_FMT_D32S8;
			q4m_null.gammaTileDraws++;
		} else {
			postKey.fs          = Q4M_FS_COLORMAP;
			postKey.lowerOrigin = 0u;
			postKey.depthFormat = Q4M_DEPTH_FMT_NONE;
			q4m_null.gammaFallbackDraws++;
		}
		if ( !q4m_keylog_record( postKey ) ) {
			q4m_null.errors++;
		}
	}

	q4m_null.frames++;
	const int interval = Q4M_StatsInterval();
	if ( interval > 0 && ( q4m_null.frames % static_cast<uint64_t>( interval ) ) == 0 ) {
		if ( q4m_nullTraceFile != NULL ) {
			std::fflush( q4m_nullTraceFile );
		}
		Q4M_Null_EmitStats();
	}
}

bool Q4M_Backend_ReadPixels( const q4m_cmd_list_t *pendingList, int x, int y, int width, int height,
                             void *pixels, int components, bool takingScreenshot ) {
	(void)x; (void)y; (void)takingScreenshot;
	if ( pendingList != NULL ) {
		Q4M_Null_ValidateCmdList( pendingList );
	}
	if ( width <= 0 || height <= 0 || pixels == NULL || ( components != 3 && components != 4 ) ) {
		return false;
	}
	const size_t stride = ( static_cast<size_t>( width ) * static_cast<size_t>( components ) + 3u ) & ~size_t(3);
	std::memset( pixels, 0, stride * static_cast<size_t>( height ) );
	return true;
}

const char *Q4M_Backend_RendererString( void ) {
	return "q4-metal null backend";
}

int Q4M_Backend_RecommendedVideoMemoryMB( void ) {
	return 4096;
}

#endif /* OPENQ4_RENDERER_MTL_MODULE */
