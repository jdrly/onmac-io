/*
 * q1mtl/tools/mkq1fixture.c — Synthetic Quake 1 2D + 3D fixture generator (id1/pak0.pak)
 *
 * SPDX-License-Identifier: GPL-2.0-or-later
 */

#include <errno.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

typedef struct {
	uint8_t *data;
	size_t len;
	size_t cap;
} q1f_buf_t;

typedef struct {
	char name[56];
	uint32_t filepos;
	uint32_t filelen;
} q1f_pak_entry_t;

typedef struct {
	char name[16];
	uint32_t filepos;
	uint32_t size;
	uint8_t type;
} q1f_wad_entry_t;

static void die(const char *msg)
{
	fprintf(stderr, "mkq1fixture: %s\n", msg);
	exit(1);
}

static void buf_reserve(q1f_buf_t *b, size_t add)
{
	size_t need = b->len + add;
	size_t ncap;
	uint8_t *p;

	if (need <= b->cap) {
		return;
	}
	ncap = b->cap ? b->cap * 2 : 65536;
	while (ncap < need) {
		ncap *= 2;
	}
	p = (uint8_t *)realloc(b->data, ncap);
	if (!p) {
		die("out of memory");
	}
	b->data = p;
	b->cap = ncap;
}

static void buf_write(q1f_buf_t *b, const void *src, size_t n)
{
	if (!n) {
		return;
	}
	buf_reserve(b, n);
	memcpy(b->data + b->len, src, n);
	b->len += n;
}

static void buf_write_u8(q1f_buf_t *b, uint8_t v)
{
	buf_write(b, &v, 1);
}

static void buf_write_u16_le(q1f_buf_t *b, uint16_t v)
{
	uint8_t d[2];
	d[0] = (uint8_t)(v & 0xFFu);
	d[1] = (uint8_t)((v >> 8) & 0xFFu);
	buf_write(b, d, 2);
}

static void buf_write_i16_le(q1f_buf_t *b, int16_t v)
{
	buf_write_u16_le(b, (uint16_t)v);
}

static void buf_write_u32_le(q1f_buf_t *b, uint32_t v)
{
	uint8_t d[4];
	d[0] = (uint8_t)(v & 0xFFu);
	d[1] = (uint8_t)((v >> 8) & 0xFFu);
	d[2] = (uint8_t)((v >> 16) & 0xFFu);
	d[3] = (uint8_t)((v >> 24) & 0xFFu);
	buf_write(b, d, 4);
}

static void buf_write_i32_le(q1f_buf_t *b, int32_t v)
{
	buf_write_u32_le(b, (uint32_t)v);
}

static void buf_write_f32_le(q1f_buf_t *b, float f)
{
	uint32_t u = 0;
	memcpy(&u, &f, sizeof(u));
	buf_write_u32_le(b, u);
}

static void buf_write_cstr(q1f_buf_t *b, const char *s)
{
	buf_write(b, s, strlen(s) + 1);
}

static void buf_align4(q1f_buf_t *b)
{
	while ((b->len & 3u) != 0) {
		buf_write_u8(b, 0);
	}
}

static void patch_u32_le(uint8_t *dst, uint32_t v)
{
	dst[0] = (uint8_t)(v & 0xFFu);
	dst[1] = (uint8_t)((v >> 8) & 0xFFu);
	dst[2] = (uint8_t)((v >> 16) & 0xFFu);
	dst[3] = (uint8_t)((v >> 24) & 0xFFu);
}

static void make_dir_p(const char *path)
{
	char tmp[4096];
	size_t len = strlen(path);
	size_t i;

	if (len == 0 || len >= sizeof(tmp)) {
		die("output path too long");
	}
	memcpy(tmp, path, len + 1);
	for (i = 1; i < len; ++i) {
		if (tmp[i] == '/') {
			tmp[i] = '\0';
			if (mkdir(tmp, 0755) != 0 && errno != EEXIST) {
				die("failed to create output directory");
			}
			tmp[i] = '/';
		}
	}
	if (mkdir(tmp, 0755) != 0 && errno != EEXIST) {
		die("failed to create output directory");
	}
}

static void build_palette(uint8_t pal[768])
{
	int i;

	pal[0] = 12;
	pal[1] = 16;
	pal[2] = 22;

	for (i = 1; i <= 15; ++i) {
		pal[i * 3 + 0] = (uint8_t)(16 + i * 2);
		pal[i * 3 + 1] = (uint8_t)(32 + i * 3);
		pal[i * 3 + 2] = (uint8_t)(46 + i * 4);
	}

	for (i = 16; i < 64; ++i) {
		int t = i - 16;
		pal[i * 3 + 0] = (uint8_t)(40 + t * 4);
		pal[i * 3 + 1] = (uint8_t)(30 + (t * 3) / 2);
		pal[i * 3 + 2] = (uint8_t)(24 + t);
	}

	for (i = 64; i < 128; ++i) {
		int t = i - 64;
		pal[i * 3 + 0] = (uint8_t)(30 + t * 2);
		pal[i * 3 + 1] = (uint8_t)(70 + t * 2);
		pal[i * 3 + 2] = (uint8_t)(50 + t * 3);
	}

	for (i = 128; i < 192; ++i) {
		int t = i - 128;
		pal[i * 3 + 0] = (uint8_t)(90 + (t * 5) / 2);
		pal[i * 3 + 1] = (uint8_t)(60 + t * 3);
		pal[i * 3 + 2] = (uint8_t)(20 + t);
	}

	for (i = 192; i < 224; ++i) {
		int t = i - 192;
		pal[i * 3 + 0] = (uint8_t)(64 + t * 6);
		pal[i * 3 + 1] = (uint8_t)(64 + t * 6);
		pal[i * 3 + 2] = (uint8_t)(72 + t * 5);
	}

	for (i = 224; i <= 254; ++i) {
		int t = i - 224;
		uint8_t r = (uint8_t)(180 + (t * 75) / 30);
		uint8_t g = (uint8_t)(120 + ((t * 135) / 30));
		uint8_t b = (uint8_t)((t & 1) ? 240 : 96);
		if (i == 252) {
			r = 64;
			g = 240;
			b = 255;
		}
		else if (i == 253) {
			r = 255;
			g = 232;
			b = 64;
		}
		else if (i == 254) {
			r = 255;
			g = 255;
			b = 255;
		}
		pal[i * 3 + 0] = r;
		pal[i * 3 + 1] = g;
		pal[i * 3 + 2] = b;
	}

	pal[255 * 3 + 0] = 255;
	pal[255 * 3 + 1] = 0;
	pal[255 * 3 + 2] = 255;
}

static uint8_t nearest_palette_index(const uint8_t pal[768], int r, int g, int b)
{
	int best = 0;
	int best_d = 1 << 30;
	int i;

	for (i = 0; i < 224; ++i) {
		int dr = (int)pal[i * 3 + 0] - r;
		int dg = (int)pal[i * 3 + 1] - g;
		int db = (int)pal[i * 3 + 2] - b;
		int d = dr * dr + dg * dg + db * db;
		if (d < best_d) {
			best_d = d;
			best = i;
		}
	}
	return (uint8_t)best;
}

static void build_colormap(const uint8_t pal[768], uint8_t cmap[64 * 256 + 1])
{
	int shade, i;

	for (shade = 0; shade < 64; ++shade) {
		int scale = 63 - shade;
		for (i = 0; i < 256; ++i) {
			if (i >= 224) {
				cmap[shade * 256 + i] = (uint8_t)i;
			}
			else {
				int r = ((int)pal[i * 3 + 0] * scale) / 63;
				int g = ((int)pal[i * 3 + 1] * scale) / 63;
				int b = ((int)pal[i * 3 + 2] * scale) / 63;
				cmap[shade * 256 + i] = nearest_palette_index(pal, r, g, b);
			}
		}
	}
	cmap[64 * 256] = 0;
}

static void build_conback_qpic(q1f_buf_t *out)
{
	const uint32_t w = 320;
	const uint32_t h = 200;
	uint32_t x, y;

	buf_write_u32_le(out, w);
	buf_write_u32_le(out, h);
	for (y = 0; y < h; ++y) {
		for (x = 0; x < w; ++x) {
			uint8_t idx;
			if (x < 4 || x >= w - 4 || y < 4 || y >= h - 4) {
				idx = 14;
			}
			else {
				uint32_t gx = (x * 8) / w;
				uint32_t gy = (y * 8) / h;
				idx = (uint8_t)(2 + ((gx + gy) % 10));
			}
			buf_write_u8(out, idx);
		}
	}
}

static void build_menu_qpic(q1f_buf_t *out, uint32_t w, uint32_t h, uint32_t seed)
{
	uint32_t x, y;
	uint8_t border = (uint8_t)(228 + (seed % 20));
	uint8_t c1 = (uint8_t)(40 + ((seed * 17) % 160));
	uint8_t c2 = (uint8_t)(132 + ((seed * 29) % 80));

	buf_write_u32_le(out, w);
	buf_write_u32_le(out, h);
	for (y = 0; y < h; ++y) {
		for (x = 0; x < w; ++x) {
			uint8_t idx;
			if (x < 2 || x + 2 >= w || y < 2 || y + 2 >= h) {
				idx = border;
			}
			else if ((((x / 6) + (y / 6) + seed) & 1u) != 0) {
				idx = c1;
			}
			else {
				idx = c2;
			}
			buf_write_u8(out, idx);
		}
	}
}

static void build_conchars(uint8_t out[128 * 128])
{
	int glyph, gy, gx;

	memset(out, 0, 128 * 128);
	for (glyph = 0; glyph < 256; ++glyph) {
		int base = glyph & 0x7F;
		int cell_x = (glyph & 0x0F) * 8;
		int cell_y = (glyph >> 4) * 8;
		uint8_t fg;

		if (base == 0 || base == 32) {
			continue;
		}
		fg = (glyph >= 128) ? 253 : 254;
		for (gy = 0; gy < 8; ++gy) {
			for (gx = 0; gx < 8; ++gx) {
				int checker = ((gx >> 1) ^ (gy >> 1)) & 1;
				out[(cell_y + gy) * 128 + (cell_x + gx)] = checker ? fg : 0;
			}
		}
	}
}

static void wad_add_lump(q1f_buf_t *wad_data, q1f_wad_entry_t *entries, size_t *count, size_t max_entries,
                         const char *name, uint8_t type, const void *payload, size_t payload_len)
{
	q1f_wad_entry_t *e;
	size_t nlen;

	if (*count >= max_entries) {
		die("too many WAD lumps");
	}
	e = &entries[(*count)++];
	memset(e, 0, sizeof(*e));
	nlen = strlen(name);
	if (nlen > 15) {
		nlen = 15;
	}
	memcpy(e->name, name, nlen);
	e->filepos = (uint32_t)(12 + wad_data->len);
	e->size = (uint32_t)payload_len;
	e->type = type;
	buf_write(wad_data, payload, payload_len);
}

static void build_gfx_wad(q1f_buf_t *out)
{
	static const char *const small_lumps[] = {
		"disc", "backtile", "ram", "net", "turtle",
		"num_minus", "anum_minus", "num_colon", "num_slash",
		"num_0", "anum_0", "num_1", "anum_1", "num_2", "anum_2",
		"num_3", "anum_3", "num_4", "anum_4", "num_5", "anum_5",
		"num_6", "anum_6", "num_7", "anum_7", "num_8", "anum_8",
		"num_9", "anum_9",
		"sb_shells", "sb_nails", "sb_rocket", "sb_cells",
		"sb_armor1", "sb_armor2", "sb_armor3",
		"sb_key1", "sb_key2", "sb_invis", "sb_invuln", "sb_suit", "sb_quad",
		"sb_sigil1", "sb_sigil2", "sb_sigil3", "sb_sigil4",
		"face1", "face_p1", "face2", "face_p2", "face3", "face_p3",
		"face4", "face_p4", "face5", "face_p5",
		"face_invis", "face_invul2", "face_inv2", "face_quad",
	};
	static const char *const weapons[] = {
		"shotgun", "sshotgun", "nailgun", "snailgun", "rlaunch", "srlaunch", "lightng",
	};
	static const char *const bars[] = { "sbar", "ibar", "scorebar" };

	q1f_wad_entry_t entries[256];
	size_t count = 0;
	q1f_buf_t data = { 0 };
	q1f_buf_t tmp = { 0 };
	uint8_t conchars[128 * 128];
	size_t i, w, a;
	uint32_t dir_ofs;

	build_conchars(conchars);
	wad_add_lump(&data, entries, &count, 256, "conchars", 0x42, conchars, sizeof(conchars));

	tmp.len = 0;
	build_conback_qpic(&tmp);
	wad_add_lump(&data, entries, &count, 256, "conback", 0x42, tmp.data, tmp.len);

	for (i = 0; i < sizeof(small_lumps) / sizeof(small_lumps[0]); ++i) {
		tmp.len = 0;
		build_menu_qpic(&tmp, 24, 24, (uint32_t)(i + 1));
		wad_add_lump(&data, entries, &count, 256, small_lumps[i], 0x42, tmp.data, tmp.len);
	}

	for (w = 0; w < sizeof(weapons) / sizeof(weapons[0]); ++w) {
		char nm[32];
		tmp.len = 0;
		build_menu_qpic(&tmp, 24, 16, (uint32_t)(100 + w * 8));
		snprintf(nm, sizeof(nm), "inv_%s", weapons[w]);
		wad_add_lump(&data, entries, &count, 256, nm, 0x42, tmp.data, tmp.len);
		snprintf(nm, sizeof(nm), "inv2_%s", weapons[w]);
		wad_add_lump(&data, entries, &count, 256, nm, 0x42, tmp.data, tmp.len);
		for (a = 1; a <= 5; ++a) {
			snprintf(nm, sizeof(nm), "inva%zu_%s", a, weapons[w]);
			wad_add_lump(&data, entries, &count, 256, nm, 0x42, tmp.data, tmp.len);
		}
	}

	for (i = 0; i < sizeof(bars) / sizeof(bars[0]); ++i) {
		tmp.len = 0;
		build_menu_qpic(&tmp, 320, 24, (uint32_t)(200 + i));
		wad_add_lump(&data, entries, &count, 256, bars[i], 0x42, tmp.data, tmp.len);
	}

	dir_ofs = (uint32_t)(12 + data.len);
	buf_write(out, "WAD2", 4);
	buf_write_u32_le(out, (uint32_t)count);
	buf_write_u32_le(out, dir_ofs);
	buf_write(out, data.data, data.len);
	for (i = 0; i < count; ++i) {
		buf_write_u32_le(out, entries[i].filepos);
		buf_write_u32_le(out, entries[i].size);
		buf_write_u32_le(out, entries[i].size);
		buf_write_u8(out, entries[i].type);
		buf_write_u8(out, 0);
		buf_write_u16_le(out, 0);
		buf_write(out, entries[i].name, 16);
	}

	free(tmp.data);
	free(data.data);
}

static void write_tga_rgba(q1f_buf_t *out, uint16_t w, uint16_t h, const uint8_t *rgba)
{
	uint8_t hdr[18];
	uint32_t x, y;

	memset(hdr, 0, sizeof(hdr));
	hdr[2] = 2;
	hdr[12] = (uint8_t)(w & 0xFFu);
	hdr[13] = (uint8_t)((w >> 8) & 0xFFu);
	hdr[14] = (uint8_t)(h & 0xFFu);
	hdr[15] = (uint8_t)((h >> 8) & 0xFFu);
	hdr[16] = 32;
	hdr[17] = 0x28;
	buf_write(out, hdr, sizeof(hdr));

	for (y = 0; y < h; ++y) {
		for (x = 0; x < w; ++x) {
			const uint8_t *p = rgba + ((size_t)y * (size_t)w + (size_t)x) * 4u;
			uint8_t bgra[4] = { p[2], p[1], p[0], p[3] };
			buf_write(out, bgra, 4);
		}
	}
}

static void build_caustic_tga(q1f_buf_t *out)
{
	uint8_t rgba[64 * 64 * 4];
	int x, y;

	for (y = 0; y < 64; ++y) {
		for (x = 0; x < 64; ++x) {
			int band = (((x + y) / 6) ^ ((x - y + 64) / 6)) & 1;
			uint8_t r = band ? 230 : 32;
			uint8_t g = band ? 245 : 70;
			uint8_t b = band ? 255 : 160;
			size_t o = ((size_t)y * 64u + (size_t)x) * 4u;
			rgba[o + 0] = r;
			rgba[o + 1] = g;
			rgba[o + 2] = b;
			rgba[o + 3] = 255;
		}
	}
	write_tga_rgba(out, 64, 64, rgba);
}

static void build_detail_tga(q1f_buf_t *out)
{
	uint8_t rgba[64 * 64 * 4];
	int x, y;

	for (y = 0; y < 64; ++y) {
		for (x = 0; x < 64; ++x) {
			int v = (((x * 3 + y * 5) & 7) < 4) ? 164 : 96;
			size_t o = ((size_t)y * 64u + (size_t)x) * 4u;
			rgba[o + 0] = (uint8_t)v;
			rgba[o + 1] = (uint8_t)v;
			rgba[o + 2] = (uint8_t)v;
			rgba[o + 3] = 255;
		}
	}
	write_tga_rgba(out, 64, 64, rgba);
}

static void build_skybox_face_tga(q1f_buf_t *out, int face)
{
	static const uint8_t kTint[6][3] = {
		{ 220, 64, 210 },
		{ 190, 56, 225 },
		{ 210, 80, 195 },
		{ 230, 72, 220 },
		{ 240, 96, 235 },
		{ 150, 48, 180 },
	};
	uint8_t rgba[64 * 64 * 4];
	int x, y;

	for (y = 0; y < 64; ++y) {
		for (x = 0; x < 64; ++x) {
			int stripe = (((x / 8) + (y / 8)) & 1) ? 18 : -18;
			int r = (int)kTint[face][0] + stripe;
			int g = (int)kTint[face][1] + stripe;
			int b = (int)kTint[face][2] + stripe;
			size_t o = ((size_t)y * 64u + (size_t)x) * 4u;
			if (r < 0) {
				r = 0;
			}
			else if (r > 255) {
				r = 255;
			}
			if (g < 0) {
				g = 0;
			}
			else if (g > 255) {
				g = 255;
			}
			if (b < 0) {
				b = 0;
			}
			else if (b > 255) {
				b = 255;
			}
			rgba[o + 0] = (uint8_t)r;
			rgba[o + 1] = (uint8_t)g;
			rgba[o + 2] = (uint8_t)b;
			rgba[o + 3] = 255;
		}
	}
	write_tga_rgba(out, 64, 64, rgba);
}

typedef struct {
	float x, y, z;
} bsp_vec3_t;

typedef struct {
	float nx, ny, nz, dist;
	int32_t type;
} bsp_plane_t;

typedef struct {
	float s[4];
	float t[4];
	int32_t miptex;
	int32_t flags;
} bsp_texinfo_t;

typedef struct {
	int16_t planenum;
	int16_t side;
	int32_t firstedge;
	int16_t numedges;
	int16_t texinfo;
	uint8_t styles[4];
	int32_t lightofs;
} bsp_face_t;

typedef struct {
	int32_t planenum;
	int16_t children[2];
	int16_t mins[3];
	int16_t maxs[3];
	uint16_t firstface;
	uint16_t numfaces;
} bsp_node_t;

typedef struct {
	int32_t contents;
	int32_t visofs;
	int16_t mins[3];
	int16_t maxs[3];
	uint16_t firstmarksurface;
	uint16_t nummarksurfaces;
	uint8_t ambient[4];
} bsp_leaf_t;

typedef struct {
	bsp_vec3_t verts[256];
	int num_verts;
	uint16_t edges[512][2];
	int num_edges;
	int32_t surfedges[1024];
	int num_surfedges;
	bsp_plane_t planes[32];
	int num_planes;
	bsp_texinfo_t texinfo[32];
	int num_texinfo;
	bsp_face_t faces[64];
	int num_faces;
	q1f_buf_t lighting;
} bsp_builder_t;

static int bsp_add_vert(bsp_builder_t *b, float x, float y, float z)
{
	int i;
	for (i = 0; i < b->num_verts; ++i) {
		if (b->verts[i].x == x && b->verts[i].y == y && b->verts[i].z == z) {
			return i;
		}
	}
	if (b->num_verts >= 256) {
		die("too many BSP vertices");
	}
	i = b->num_verts++;
	b->verts[i].x = x;
	b->verts[i].y = y;
	b->verts[i].z = z;
	return i;
}

static int bsp_add_edge(bsp_builder_t *b, uint16_t v0, uint16_t v1)
{
	int i;
	for (i = 1; i < b->num_edges; ++i) {
		if (b->edges[i][0] == v0 && b->edges[i][1] == v1) {
			return i;
		}
		if (b->edges[i][0] == v1 && b->edges[i][1] == v0) {
			return -i;
		}
	}
	if (b->num_edges >= 512) {
		die("too many BSP edges");
	}
	i = b->num_edges++;
	b->edges[i][0] = v0;
	b->edges[i][1] = v1;
	return i;
}

static int bsp_add_plane(bsp_builder_t *b, float nx, float ny, float nz, float dist, int32_t type)
{
	int idx = b->num_planes++;
	b->planes[idx].nx = nx;
	b->planes[idx].ny = ny;
	b->planes[idx].nz = nz;
	b->planes[idx].dist = dist;
	b->planes[idx].type = type;
	return idx;
}

static int bsp_add_texinfo(bsp_builder_t *b,
                           float s0, float s1, float s2, float s3,
                           float t0, float t1, float t2, float t3,
                           int32_t miptex, int32_t flags)
{
	int idx = b->num_texinfo++;
	b->texinfo[idx].s[0] = s0; b->texinfo[idx].s[1] = s1; b->texinfo[idx].s[2] = s2; b->texinfo[idx].s[3] = s3;
	b->texinfo[idx].t[0] = t0; b->texinfo[idx].t[1] = t1; b->texinfo[idx].t[2] = t2; b->texinfo[idx].t[3] = t3;
	b->texinfo[idx].miptex = miptex;
	b->texinfo[idx].flags = flags;
	return idx;
}

static int bsp_add_quad(bsp_builder_t *b, int planenum, int side, int texinfo_idx,
                        const bsp_vec3_t q[4], int lit_mode)
{
	int fi = b->num_faces++;
	bsp_face_t *f = &b->faces[fi];
	int i;
	uint16_t vi[4];

	for (i = 0; i < 4; ++i) {
		vi[i] = (uint16_t)bsp_add_vert(b, q[i].x, q[i].y, q[i].z);
	}
	f->planenum = (int16_t)planenum;
	f->side = (int16_t)side;
	f->firstedge = b->num_surfedges;
	f->numedges = 4;
	f->texinfo = (int16_t)texinfo_idx;

	for (i = 0; i < 4; ++i) {
		b->surfedges[b->num_surfedges++] = bsp_add_edge(b, vi[i], vi[(i + 1) & 3]);
	}

	if (lit_mode == 0) {
		f->styles[0] = 255;
		f->styles[1] = 255;
		f->styles[2] = 255;
		f->styles[3] = 255;
		f->lightofs = -1;
	}
	else {
		const bsp_texinfo_t *ti = &b->texinfo[texinfo_idx];
		float mins[2] = { 1e9f, 1e9f };
		float maxs[2] = { -1e9f, -1e9f };
		int smax, tmax, s, t;

		for (i = 0; i < 4; ++i) {
			float sv = q[i].x * ti->s[0] + q[i].y * ti->s[1] + q[i].z * ti->s[2] + ti->s[3];
			float tv = q[i].x * ti->t[0] + q[i].y * ti->t[1] + q[i].z * ti->t[2] + ti->t[3];
			if (sv < mins[0]) mins[0] = sv;
			if (sv > maxs[0]) maxs[0] = sv;
			if (tv < mins[1]) mins[1] = tv;
			if (tv > maxs[1]) maxs[1] = tv;
		}
		smax = ((int)ceilf(maxs[0] / 16.0f) - (int)floorf(mins[0] / 16.0f)) + 1;
		tmax = ((int)ceilf(maxs[1] / 16.0f) - (int)floorf(mins[1] / 16.0f)) + 1;

		f->lightofs = (int32_t)b->lighting.len;
		f->styles[0] = 0;
		f->styles[1] = (lit_mode == 2) ? 1 : 255;
		f->styles[2] = 255;
		f->styles[3] = 255;

		for (t = 0; t < tmax; ++t) {
			for (s = 0; s < smax; ++s) {
				uint8_t v;
				if (lit_mode == 3) {
					v = 192;
				}
				else {
					int grad = 48 + (s * 160) / (smax > 1 ? smax - 1 : 1) + (t * 40) / (tmax > 1 ? tmax - 1 : 1);
					if (grad > 235) grad = 235;
					v = (uint8_t)grad;
				}
				buf_write_u8(&b->lighting, v);
			}
		}
		if (lit_mode == 2) {
			for (t = 0; t < tmax; ++t) {
				for (s = 0; s < smax; ++s) {
					uint8_t v = (uint8_t)(24 + ((s + t) & 1) * 48);
					buf_write_u8(&b->lighting, v);
				}
			}
		}
	}
	return fi;
}

static void write_miptex(q1f_buf_t *dst, const char *name, uint32_t w, uint32_t h, const uint8_t *mip0)
{
	char nm[16];
	uint32_t off0 = 40;
	uint32_t off1 = off0 + w * h;
	uint32_t off2 = off1 + (w / 2) * (h / 2);
	uint32_t off3 = off2 + (w / 4) * (h / 4);
	uint32_t x, y;

	memset(nm, 0, sizeof(nm));
	strncpy(nm, name, 15);
	buf_write(dst, nm, 16);
	buf_write_u32_le(dst, w);
	buf_write_u32_le(dst, h);
	buf_write_u32_le(dst, off0);
	buf_write_u32_le(dst, off1);
	buf_write_u32_le(dst, off2);
	buf_write_u32_le(dst, off3);

	buf_write(dst, mip0, (size_t)w * (size_t)h);
	for (y = 0; y < h / 2; ++y) {
		for (x = 0; x < w / 2; ++x) {
			buf_write_u8(dst, mip0[(y * 2) * w + (x * 2)]);
		}
	}
	for (y = 0; y < h / 4; ++y) {
		for (x = 0; x < w / 4; ++x) {
			buf_write_u8(dst, mip0[(y * 4) * w + (x * 4)]);
		}
	}
	for (y = 0; y < h / 8; ++y) {
		for (x = 0; x < w / 8; ++x) {
			buf_write_u8(dst, mip0[(y * 8) * w + (x * 8)]);
		}
	}
}

static void build_bsp_textures(q1f_buf_t *out)
{
	const int num_tex = 10;
	uint32_t offsets[10];
	q1f_buf_t blobs[10];
	uint8_t tex64[64 * 64];
	uint8_t sky256[256 * 128];
	int i, x, y;
	uint32_t cur_off;

	memset(blobs, 0, sizeof(blobs));

	for (y = 0; y < 64; ++y) {
		for (x = 0; x < 64; ++x) {
			int brick_row = y / 16;
			int bx = (x + (brick_row & 1) * 16) % 32;
			int by = y % 16;
			if (bx < 2 || by < 2) {
				tex64[y * 64 + x] = 20;
			}
			else if (x >= 26 && x < 38 && y >= 26 && y < 38) {
				tex64[y * 64 + x] = ((x + y) & 2) ? 252 : 253;
			}
			else {
				tex64[y * 64 + x] = (uint8_t)(34 + ((x / 4 + y / 4) % 16));
			}
		}
	}
	write_miptex(&blobs[0], "wall_fb", 64, 64, tex64);

	for (y = 0; y < 64; ++y) {
		for (x = 0; x < 64; ++x) {
			int ch = ((x / 8) + (y / 8)) & 1;
			tex64[y * 64 + x] = ch ? 204 : 196;
		}
	}
	write_miptex(&blobs[1], "wall_caustic", 64, 64, tex64);

	for (y = 0; y < 64; ++y) {
		for (x = 0; x < 64; ++x) {
			int tile = ((x / 16) + (y / 16)) & 1;
			int edge = (x % 16 == 0 || y % 16 == 0);
			tex64[y * 64 + x] = edge ? 66 : (tile ? 96 : 82);
		}
	}
	write_miptex(&blobs[2], "floor_tile", 64, 64, tex64);

	for (y = 0; y < 128; ++y) {
		for (x = 0; x < 256; ++x) {
			if (x < 128) {
				int cx = (x - 64);
				int cy = (y - 64);
				int band = ((x / 16) ^ (y / 16)) & 1;
				int cloud = (cx * cx + cy * cy < 1200) || (band && ((x & 15) > 4) && ((y & 15) > 4));
				sky256[y * 256 + x] = cloud ? 254 : 0;
			}
			else {
				int gx = x - 128;
				sky256[y * 256 + x] = (uint8_t)(5 + ((y * 10) / 128) + ((gx / 32) & 1));
			}
		}
	}
	write_miptex(&blobs[3], "sky1", 256, 128, sky256);

	for (y = 0; y < 64; ++y) {
		for (x = 0; x < 64; ++x) {
			int wv = ((x / 8) ^ (y / 8)) & 1;
			tex64[y * 64 + x] = wv ? 14 : 216;
		}
	}
	write_miptex(&blobs[4], "*water1", 64, 64, tex64);

	for (y = 0; y < 64; ++y) {
		for (x = 0; x < 64; ++x) {
			int wv = ((x / 8) + (y / 8)) & 1;
			tex64[y * 64 + x] = wv ? 176 : 140;
		}
	}
	write_miptex(&blobs[5], "*lava1", 64, 64, tex64);

	for (y = 0; y < 64; ++y) {
		for (x = 0; x < 64; ++x) {
			int wv = ((x / 8) ^ (y / 8)) & 1;
			tex64[y * 64 + x] = wv ? 116 : 74;
		}
	}
	write_miptex(&blobs[6], "*slime1", 64, 64, tex64);

	for (y = 0; y < 64; ++y) {
		for (x = 0; x < 64; ++x) {
			int ring = (((x - 32) * (x - 32) + (y - 32) * (y - 32)) / 64) & 1;
			tex64[y * 64 + x] = ring ? 220 : 28;
		}
	}
	write_miptex(&blobs[7], "*teleport1", 64, 64, tex64);

	for (y = 0; y < 64; ++y) {
		for (x = 0; x < 64; ++x) {
			int bar = (x % 16 < 4) || (y % 16 < 4);
			tex64[y * 64 + x] = bar ? 208 : 255;
		}
	}
	write_miptex(&blobs[8], "{fence1", 64, 64, tex64);

	for (y = 0; y < 64; ++y) {
		for (x = 0; x < 64; ++x) {
			int stripe = ((x / 8) + (y / 8)) & 1;
			tex64[y * 64 + x] = stripe ? 168 : 136;
		}
	}
	write_miptex(&blobs[9], "bmodel_tex", 64, 64, tex64);

	cur_off = (uint32_t)(4 + num_tex * 4);
	for (i = 0; i < num_tex; ++i) {
		offsets[i] = cur_off;
		cur_off += (uint32_t)blobs[i].len;
	}

	buf_write_i32_le(out, num_tex);
	for (i = 0; i < num_tex; ++i) {
		buf_write_u32_le(out, offsets[i]);
	}
	for (i = 0; i < num_tex; ++i) {
		buf_write(out, blobs[i].data, blobs[i].len);
		free(blobs[i].data);
	}
}

static void build_bsp_map(q1f_buf_t *out)
{
	static const char kEntities[] =
		"{\n"
		"\"classname\" \"worldspawn\"\n"
		"\"message\" \"q1mtl_box\"\n"
		"}\n"
		"{\n"
		"\"classname\" \"info_player_start\"\n"
		"\"origin\" \"-160 0 24\"\n"
		"\"angle\" \"0\"\n"
		"}\n"
		"{\n"
		"\"classname\" \"light\"\n"
		"\"origin\" \"0 0 128\"\n"
		"\"light\" \"300\"\n"
		"}\n"
		"{\n"
		"\"classname\" \"func_wall\"\n"
		"\"model\" \"*1\"\n"
		"}\n";

	bsp_builder_t b;
	q1f_buf_t lumps[15];
	bsp_node_t nodes[13];
	bsp_leaf_t leafs[3];
	uint16_t marksurfaces[16];
	int i;
	uint32_t lump_ofs[15];
	uint32_t lump_len[15];

	memset(&b, 0, sizeof(b));
	memset(lumps, 0, sizeof(lumps));
	b.num_edges = 1;

	bsp_add_plane(&b, -1.0f, 0.0f, 0.0f, -256.0f, 3);
	bsp_add_plane(&b,  1.0f, 0.0f, 0.0f, -256.0f, 0);
	bsp_add_plane(&b,  0.0f, -1.0f, 0.0f, -256.0f, 4);
	bsp_add_plane(&b,  0.0f,  1.0f, 0.0f, -256.0f, 1);
	bsp_add_plane(&b,  0.0f, 0.0f, -1.0f, -256.0f, 5);
	bsp_add_plane(&b,  0.0f, 0.0f,  1.0f,  -64.0f, 2);
	bsp_add_plane(&b, -1.0f, 0.0f, 0.0f, -192.0f, 3);

	bsp_add_plane(&b, -1.0f, 0.0f, 0.0f,  -96.0f, 3);
	bsp_add_plane(&b,  1.0f, 0.0f, 0.0f,  160.0f, 0);
	bsp_add_plane(&b,  0.0f,  1.0f, 0.0f, -128.0f, 1);
	bsp_add_plane(&b,  0.0f, -1.0f, 0.0f,  192.0f, 4);
	bsp_add_plane(&b,  0.0f, 0.0f, -1.0f,   32.0f, 5);
	bsp_add_plane(&b,  0.0f, 0.0f,  1.0f,   32.0f, 2);

	bsp_add_texinfo(&b, 0, -1, 0, 0,  0, 0, -1, 0, 3, 1);
	bsp_add_texinfo(&b, 0, -1, 0, 0,  0, 0, -1, 0, 0, 0);
	bsp_add_texinfo(&b, 0, -1, 0, 0,  0, 0, -1, 0, 1, 0);
	bsp_add_texinfo(&b, 0, -1, 0, 0,  0, 0, -1, 0, 4, 1);
	bsp_add_texinfo(&b, 1,  0, 0, 0,  0, 0, -1, 0, 0, 0);
	bsp_add_texinfo(&b, 1,  0, 0, 0,  0, 0, -1, 0, 6, 1);
	bsp_add_texinfo(&b, 1,  0, 0, 0,  0, 0, -1, 0, 7, 1);
	bsp_add_texinfo(&b, 1,  0, 0, 0,  0, 1,  0, 0, 3, 1);
	bsp_add_texinfo(&b, 1,  0, 0, 0,  0, 1,  0, 0, 2, 0);
	bsp_add_texinfo(&b, 1,  0, 0, 0,  0, 1,  0, 0, 4, 1);
	bsp_add_texinfo(&b, 1,  0, 0, 0,  0, 1,  0, 0, 5, 1);
	bsp_add_texinfo(&b, 0, -1, 0, 0,  0, 0, -1, 0, 8, 0);
	bsp_add_texinfo(&b, 0, -1, 0, 0,  0, 0, -1, 0, 9, 0);
	bsp_add_texinfo(&b, 1,  0, 0, 0,  0, 0, -1, 0, 9, 0);
	bsp_add_texinfo(&b, 1,  0, 0, 0,  0, 1,  0, 0, 9, 0);

	{
		const bsp_vec3_t q0[4] = { {256, 256, 256}, {256, -256, 256}, {256, -256, 160}, {256, 256, 160} };
		bsp_add_quad(&b, 0, 0, 0, q0, 0);

		const bsp_vec3_t q1[4] = { {256, 256, 160}, {256, 64, 160}, {256, 64, -64}, {256, 256, -64} };
		bsp_add_quad(&b, 0, 0, 1, q1, 2);

		const bsp_vec3_t q2[4] = { {256, 64, 160}, {256, -160, 160}, {256, -160, 24}, {256, 64, 24} };
		bsp_add_quad(&b, 0, 0, 2, q2, 2);

		const bsp_vec3_t q3[4] = { {256, 64, 24}, {256, -160, 24}, {256, -160, -64}, {256, 64, -64} };
		bsp_add_quad(&b, 0, 0, 3, q3, 0);

		const bsp_vec3_t q4[4] = { {256, -160, 160}, {256, -256, 160}, {256, -256, -64}, {256, -160, -64} };
		bsp_add_quad(&b, 0, 0, 1, q4, 2);

		const bsp_vec3_t q5[4] = { {-256, -256, 256}, {-256, 256, 256}, {-256, 256, -64}, {-256, -256, -64} };
		bsp_add_quad(&b, 1, 0, 1, q5, 1);

		const bsp_vec3_t q6[4] = { {-256, 256, 256}, {256, 256, 256}, {256, 256, 48}, {-256, 256, 48} };
		bsp_add_quad(&b, 2, 0, 4, q6, 1);

		const bsp_vec3_t q7[4] = { {-256, 256, 48}, {256, 256, 48}, {256, 256, -64}, {-256, 256, -64} };
		bsp_add_quad(&b, 2, 0, 5, q7, 0);

		const bsp_vec3_t q8[4] = { {256, -256, 256}, {-256, -256, 256}, {-256, -256, 48}, {256, -256, 48} };
		bsp_add_quad(&b, 3, 0, 4, q8, 1);

		const bsp_vec3_t q9[4] = { {256, -256, 48}, {-256, -256, 48}, {-256, -256, -64}, {256, -256, -64} };
		bsp_add_quad(&b, 3, 0, 6, q9, 0);

		const bsp_vec3_t q10[4] = { {-256, 256, 256}, {-256, -256, 256}, {256, -256, 256}, {256, 256, 256} };
		bsp_add_quad(&b, 4, 0, 7, q10, 0);

		const bsp_vec3_t q11[4] = { {256, 256, -64}, {256, 0, -64}, {-256, 0, -64}, {-256, 256, -64} };
		bsp_add_quad(&b, 5, 0, 8, q11, 2);

		const bsp_vec3_t q12[4] = { {64, 0, -64}, {64, -256, -64}, {-256, -256, -64}, {-256, 0, -64} };
		bsp_add_quad(&b, 5, 0, 8, q12, 1);

		const bsp_vec3_t q13[4] = { {256, 0, -64}, {256, -128, -64}, {64, -128, -64}, {64, 0, -64} };
		bsp_add_quad(&b, 5, 0, 9, q13, 0);

		const bsp_vec3_t q14[4] = { {256, -128, -64}, {256, -256, -64}, {64, -256, -64}, {64, -128, -64} };
		bsp_add_quad(&b, 5, 0, 10, q14, 0);

		const bsp_vec3_t q15[4] = { {192, 208, 128}, {192, 96, 128}, {192, 96, -64}, {192, 208, -64} };
		bsp_add_quad(&b, 6, 0, 11, q15, 3);

		const bsp_vec3_t b0[4] = { {96, -128, 32}, {96, -192, 32}, {96, -192, -32}, {96, -128, -32} };
		bsp_add_quad(&b, 7, 0, 12, b0, 3);
		const bsp_vec3_t b1[4] = { {160, -192, 32}, {160, -128, 32}, {160, -128, -32}, {160, -192, -32} };
		bsp_add_quad(&b, 8, 0, 12, b1, 3);
		const bsp_vec3_t b2[4] = { {160, -128, 32}, {96, -128, 32}, {96, -128, -32}, {160, -128, -32} };
		bsp_add_quad(&b, 9, 0, 13, b2, 3);
		const bsp_vec3_t b3[4] = { {96, -192, 32}, {160, -192, 32}, {160, -192, -32}, {96, -192, -32} };
		bsp_add_quad(&b, 10, 0, 13, b3, 3);
		const bsp_vec3_t b4[4] = { {160, -128, 32}, {160, -192, 32}, {96, -192, 32}, {96, -128, 32} };
		bsp_add_quad(&b, 12, 0, 14, b4, 3);
		const bsp_vec3_t b5[4] = { {96, -128, -32}, {96, -192, -32}, {160, -192, -32}, {160, -128, -32} };
		bsp_add_quad(&b, 11, 0, 14, b5, 3);
	}

	memset(nodes, 0, sizeof(nodes));
	{
		static const uint16_t kNodeFirst[7] = { 0, 5, 6, 8, 10, 11, 15 };
		static const uint16_t kNodeCount[7] = { 5, 1, 2, 2,  1,  4,  1 };
		static const int32_t kSubPlane[6] = { 7, 8, 9, 10, 12, 11 };
		for (i = 0; i < 7; ++i) {
			nodes[i].planenum = i;
			nodes[i].children[0] = (i < 6) ? (int16_t)(i + 1) : (int16_t)(-2);
			nodes[i].children[1] = (i < 6) ? (int16_t)(-1) : (int16_t)(-3);
			nodes[i].mins[0] = -256; nodes[i].mins[1] = -256; nodes[i].mins[2] = -64;
			nodes[i].maxs[0] =  256; nodes[i].maxs[1] =  256; nodes[i].maxs[2] = 256;
			nodes[i].firstface = kNodeFirst[i];
			nodes[i].numfaces = kNodeCount[i];
		}
		for (i = 0; i < 6; ++i) {
			nodes[7 + i].planenum = kSubPlane[i];
			nodes[7 + i].children[0] = (int16_t)(-2);
			nodes[7 + i].children[1] = (i < 5) ? (int16_t)(7 + i + 1) : (int16_t)(-1);
			nodes[7 + i].mins[0] =  96; nodes[7 + i].mins[1] = -192; nodes[7 + i].mins[2] = -32;
			nodes[7 + i].maxs[0] = 160; nodes[7 + i].maxs[1] = -128; nodes[7 + i].maxs[2] =  32;
			nodes[7 + i].firstface = (uint16_t)(16 + i);
			nodes[7 + i].numfaces = 1;
		}
	}

	{
		static const uint16_t kMarks[16] = { 0, 1, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 2 };
		memcpy(marksurfaces, kMarks, sizeof(marksurfaces));
	}

	memset(leafs, 0, sizeof(leafs));
	leafs[0].contents = -2;
	leafs[0].visofs = -1;

	leafs[1].contents = -1;
	leafs[1].visofs = 0;
	leafs[1].mins[0] = -256; leafs[1].mins[1] = -256; leafs[1].mins[2] = -64;
	leafs[1].maxs[0] =  192; leafs[1].maxs[1] =  256; leafs[1].maxs[2] = 256;
	leafs[1].firstmarksurface = 0;
	leafs[1].nummarksurfaces = 15;

	leafs[2].contents = -3;
	leafs[2].visofs = 0;
	leafs[2].mins[0] =  192; leafs[2].mins[1] = -256; leafs[2].mins[2] = -64;
	leafs[2].maxs[0] =  256; leafs[2].maxs[1] =  256; leafs[2].maxs[2] = 256;
	leafs[2].firstmarksurface = 15;
	leafs[2].nummarksurfaces = 1;

	buf_write(&lumps[0], kEntities, sizeof(kEntities));

	for (i = 0; i < b.num_planes; ++i) {
		buf_write_f32_le(&lumps[1], b.planes[i].nx);
		buf_write_f32_le(&lumps[1], b.planes[i].ny);
		buf_write_f32_le(&lumps[1], b.planes[i].nz);
		buf_write_f32_le(&lumps[1], b.planes[i].dist);
		buf_write_i32_le(&lumps[1], b.planes[i].type);
	}

	build_bsp_textures(&lumps[2]);

	for (i = 0; i < b.num_verts; ++i) {
		buf_write_f32_le(&lumps[3], b.verts[i].x);
		buf_write_f32_le(&lumps[3], b.verts[i].y);
		buf_write_f32_le(&lumps[3], b.verts[i].z);
	}

	buf_write_u8(&lumps[4], 0x03);

	for (i = 0; i < 13; ++i) {
		buf_write_i32_le(&lumps[5], nodes[i].planenum);
		buf_write_i16_le(&lumps[5], nodes[i].children[0]);
		buf_write_i16_le(&lumps[5], nodes[i].children[1]);
		buf_write_i16_le(&lumps[5], nodes[i].mins[0]);
		buf_write_i16_le(&lumps[5], nodes[i].mins[1]);
		buf_write_i16_le(&lumps[5], nodes[i].mins[2]);
		buf_write_i16_le(&lumps[5], nodes[i].maxs[0]);
		buf_write_i16_le(&lumps[5], nodes[i].maxs[1]);
		buf_write_i16_le(&lumps[5], nodes[i].maxs[2]);
		buf_write_u16_le(&lumps[5], nodes[i].firstface);
		buf_write_u16_le(&lumps[5], nodes[i].numfaces);
	}

	for (i = 0; i < b.num_texinfo; ++i) {
		int k;
		for (k = 0; k < 4; ++k) buf_write_f32_le(&lumps[6], b.texinfo[i].s[k]);
		for (k = 0; k < 4; ++k) buf_write_f32_le(&lumps[6], b.texinfo[i].t[k]);
		buf_write_i32_le(&lumps[6], b.texinfo[i].miptex);
		buf_write_i32_le(&lumps[6], b.texinfo[i].flags);
	}

	for (i = 0; i < b.num_faces; ++i) {
		buf_write_i16_le(&lumps[7], b.faces[i].planenum);
		buf_write_i16_le(&lumps[7], b.faces[i].side);
		buf_write_i32_le(&lumps[7], b.faces[i].firstedge);
		buf_write_i16_le(&lumps[7], b.faces[i].numedges);
		buf_write_i16_le(&lumps[7], b.faces[i].texinfo);
		buf_write(&lumps[7], b.faces[i].styles, 4);
		buf_write_i32_le(&lumps[7], b.faces[i].lightofs);
	}

	buf_write(&lumps[8], b.lighting.data, b.lighting.len);

	buf_write_i32_le(&lumps[9], 0);
	buf_write_i16_le(&lumps[9], -1);
	buf_write_i16_le(&lumps[9], -2);

	for (i = 0; i < 3; ++i) {
		buf_write_i32_le(&lumps[10], leafs[i].contents);
		buf_write_i32_le(&lumps[10], leafs[i].visofs);
		buf_write_i16_le(&lumps[10], leafs[i].mins[0]);
		buf_write_i16_le(&lumps[10], leafs[i].mins[1]);
		buf_write_i16_le(&lumps[10], leafs[i].mins[2]);
		buf_write_i16_le(&lumps[10], leafs[i].maxs[0]);
		buf_write_i16_le(&lumps[10], leafs[i].maxs[1]);
		buf_write_i16_le(&lumps[10], leafs[i].maxs[2]);
		buf_write_u16_le(&lumps[10], leafs[i].firstmarksurface);
		buf_write_u16_le(&lumps[10], leafs[i].nummarksurfaces);
		buf_write(&lumps[10], leafs[i].ambient, 4);
	}

	for (i = 0; i < 16; ++i) {
		buf_write_u16_le(&lumps[11], marksurfaces[i]);
	}

	for (i = 0; i < b.num_edges; ++i) {
		buf_write_u16_le(&lumps[12], b.edges[i][0]);
		buf_write_u16_le(&lumps[12], b.edges[i][1]);
	}

	for (i = 0; i < b.num_surfedges; ++i) {
		buf_write_i32_le(&lumps[13], b.surfedges[i]);
	}

	{
		float m0_mins[3] = { -256.0f, -256.0f, -64.0f };
		float m0_maxs[3] = {  256.0f,  256.0f, 256.0f };
		float m1_mins[3] = {   96.0f, -192.0f, -32.0f };
		float m1_maxs[3] = {  160.0f, -128.0f,  32.0f };
		int k;

		for (k = 0; k < 3; ++k) buf_write_f32_le(&lumps[14], m0_mins[k]);
		for (k = 0; k < 3; ++k) buf_write_f32_le(&lumps[14], m0_maxs[k]);
		for (k = 0; k < 3; ++k) buf_write_f32_le(&lumps[14], 0.0f);
		buf_write_i32_le(&lumps[14], 0);
		buf_write_i32_le(&lumps[14], 0);
		buf_write_i32_le(&lumps[14], 0);
		buf_write_i32_le(&lumps[14], 0);
		buf_write_i32_le(&lumps[14], 2);
		buf_write_i32_le(&lumps[14], 0);
		buf_write_i32_le(&lumps[14], 16);

		for (k = 0; k < 3; ++k) buf_write_f32_le(&lumps[14], m1_mins[k]);
		for (k = 0; k < 3; ++k) buf_write_f32_le(&lumps[14], m1_maxs[k]);
		for (k = 0; k < 3; ++k) buf_write_f32_le(&lumps[14], 0.0f);
		buf_write_i32_le(&lumps[14], 7);
		buf_write_i32_le(&lumps[14], 0);
		buf_write_i32_le(&lumps[14], 0);
		buf_write_i32_le(&lumps[14], 0);
		buf_write_i32_le(&lumps[14], 0);
		buf_write_i32_le(&lumps[14], 16);
		buf_write_i32_le(&lumps[14], 6);
	}

	buf_write_i32_le(out, 29);
	for (i = 0; i < 15; ++i) {
		buf_write_u32_le(out, 0);
		buf_write_u32_le(out, 0);
	}

	for (i = 0; i < 15; ++i) {
		buf_align4(out);
		lump_ofs[i] = (uint32_t)out->len;
		lump_len[i] = (uint32_t)lumps[i].len;
		buf_write(out, lumps[i].data, lumps[i].len);
		free(lumps[i].data);
	}

	for (i = 0; i < 15; ++i) {
		patch_u32_le(out->data + 4 + i * 8 + 0, lump_ofs[i]);
		patch_u32_le(out->data + 4 + i * 8 + 4, lump_len[i]);
	}

	free(b.lighting.data);
}

static void build_mdl_cube(q1f_buf_t *out)
{
	static const uint8_t kVerts[2][8][3] = {
		{
			{  32,  32,  32 }, { 224,  32,  32 }, { 224, 224,  32 }, {  32, 224,  32 },
			{  32,  32, 224 }, { 224,  32, 224 }, { 224, 224, 224 }, {  32, 224, 224 },
		},
		{
			{  48,  48,  40 }, { 208,  48,  40 }, { 208, 208,  40 }, {  48, 208,  40 },
			{  48,  48, 240 }, { 208,  48, 240 }, { 208, 208, 240 }, {  48, 208, 240 },
		},
	};
	static const int32_t kTris[12][3] = {
		{ 0, 1, 2 }, { 0, 2, 3 },
		{ 4, 6, 5 }, { 4, 7, 6 },
		{ 0, 4, 5 }, { 0, 5, 1 },
		{ 2, 6, 7 }, { 2, 7, 3 },
		{ 1, 5, 6 }, { 1, 6, 2 },
		{ 3, 7, 4 }, { 3, 4, 0 },
	};
	static const int32_t kST[8][2] = {
		{ 0, 0 }, { 31, 0 }, { 31, 31 }, { 0, 31 },
		{ 0, 0 }, { 31, 0 }, { 31, 31 }, { 0, 31 },
	};
	static const uint8_t kCornerNorms[8] = { 114, 99, 73, 26, 131, 138, 45, 24 };
	int i, f, x, y;

	buf_write(out, "IDPO", 4);
	buf_write_i32_le(out, 6);
	buf_write_f32_le(out, 0.25f);
	buf_write_f32_le(out, 0.25f);
	buf_write_f32_le(out, 0.25f);
	buf_write_f32_le(out, -32.0f);
	buf_write_f32_le(out, -32.0f);
	buf_write_f32_le(out, -32.0f);
	buf_write_f32_le(out, 48.0f);
	buf_write_f32_le(out, 0.0f);
	buf_write_f32_le(out, 0.0f);
	buf_write_f32_le(out, 16.0f);
	buf_write_i32_le(out, 1);
	buf_write_i32_le(out, 32);
	buf_write_i32_le(out, 32);
	buf_write_i32_le(out, 8);
	buf_write_i32_le(out, 12);
	buf_write_i32_le(out, 2);
	buf_write_i32_le(out, 0);
	buf_write_i32_le(out, 0);
	buf_write_f32_le(out, 1024.0f);

	buf_write_i32_le(out, 0);
	for (y = 0; y < 32; ++y) {
		for (x = 0; x < 32; ++x) {
			uint8_t c;
			if (x >= 10 && x < 22 && y >= 10 && y < 22) {
				c = 252;
			}
			else {
				c = (uint8_t)((((x / 4) + (y / 4)) & 1) ? 160 : 50);
			}
			buf_write_u8(out, c);
		}
	}

	for (i = 0; i < 8; ++i) {
		buf_write_i32_le(out, 0);
		buf_write_i32_le(out, kST[i][0]);
		buf_write_i32_le(out, kST[i][1]);
	}

	for (i = 0; i < 12; ++i) {
		buf_write_i32_le(out, 1);
		buf_write_i32_le(out, kTris[i][0]);
		buf_write_i32_le(out, kTris[i][1]);
		buf_write_i32_le(out, kTris[i][2]);
	}

	for (f = 0; f < 2; ++f) {
		char fname[16];
		memset(fname, 0, sizeof(fname));
		snprintf(fname, sizeof(fname), "pose%d", f);
		buf_write_i32_le(out, 0);
		buf_write_u8(out, 32); buf_write_u8(out, 32); buf_write_u8(out, 32); buf_write_u8(out, 0);
		buf_write_u8(out, 240); buf_write_u8(out, 240); buf_write_u8(out, 240); buf_write_u8(out, 0);
		buf_write(out, fname, 16);
		for (i = 0; i < 8; ++i) {
			buf_write_u8(out, kVerts[f][i][0]);
			buf_write_u8(out, kVerts[f][i][1]);
			buf_write_u8(out, kVerts[f][i][2]);
			buf_write_u8(out, kCornerNorms[i]);
		}
	}
}

static void build_spr_icon(q1f_buf_t *out)
{
	int x, y;

	buf_write(out, "IDSP", 4);
	buf_write_i32_le(out, 1);
	buf_write_i32_le(out, 2);
	buf_write_f32_le(out, 16.0f);
	buf_write_i32_le(out, 16);
	buf_write_i32_le(out, 16);
	buf_write_i32_le(out, 1);
	buf_write_f32_le(out, 0.0f);
	buf_write_i32_le(out, 0);

	buf_write_i32_le(out, 0);
	buf_write_i32_le(out, -8);
	buf_write_i32_le(out, 8);
	buf_write_i32_le(out, 16);
	buf_write_i32_le(out, 16);
	for (y = 0; y < 16; ++y) {
		for (x = 0; x < 16; ++x) {
			int dx = x - 8;
			int dy = y - 8;
			uint8_t c = (dx * dx + dy * dy <= 36) ? 253 : 255;
			buf_write_u8(out, c);
		}
	}
}

static void mvd_write_packet(q1f_buf_t *mvd, uint8_t msec, uint8_t cmd, const q1f_buf_t *payload)
{
	buf_write_u8(mvd, msec);
	buf_write_u8(mvd, cmd);
	buf_write_u32_le(mvd, (uint32_t)payload->len);
	buf_write(mvd, payload->data, payload->len);
}

static void mvd_write_coord(q1f_buf_t *b, float v)
{
	buf_write_i16_le(b, (int16_t)(v * 8.0f));
}

static void mvd_write_angle(q1f_buf_t *b, float deg)
{
	int a = (int)((deg * 256.0f) / 360.0f) & 255;
	buf_write_u8(b, (uint8_t)a);
}

static void mvd_write_angle16(q1f_buf_t *b, float deg)
{
	int a = (int)((deg * 65536.0f) / 360.0f) & 65535;
	buf_write_u16_le(b, (uint16_t)a);
}

static void mvd_write_baseline(q1f_buf_t *pkt, uint16_t entnum, uint8_t modelidx, float x, float y, float z)
{
	buf_write_u8(pkt, 22);
	buf_write_u16_le(pkt, entnum);
	buf_write_u8(pkt, modelidx);
	buf_write_u8(pkt, 0);
	buf_write_u8(pkt, 0);
	buf_write_u8(pkt, 0);
	mvd_write_coord(pkt, x); mvd_write_angle(pkt, 0.0f);
	mvd_write_coord(pkt, y); mvd_write_angle(pkt, 0.0f);
	mvd_write_coord(pkt, z); mvd_write_angle(pkt, 0.0f);
}

static void mvd_write_packet_ent(q1f_buf_t *pkt, uint16_t entnum, uint8_t modelidx, uint8_t frame,
                                 uint8_t effects, float x, float y, float z, float yaw)
{
	uint16_t bits = (uint16_t)(entnum & 511u) | (1u << 9) | (1u << 10) | (1u << 11) | (1u << 12) | (1u << 13) | (1u << 15);
	uint8_t more = (1u << 2) | (effects ? (1u << 5) : 0u);

	buf_write_u16_le(pkt, bits);
	buf_write_u8(pkt, more);
	buf_write_u8(pkt, modelidx);
	buf_write_u8(pkt, frame);
	if (effects) {
		buf_write_u8(pkt, effects);
	}
	mvd_write_coord(pkt, x);
	mvd_write_coord(pkt, y);
	mvd_write_angle(pkt, yaw);
	mvd_write_coord(pkt, z);
}

static void build_mvd_demo(q1f_buf_t *out, int players, int beams)
{
	static const float kMoveVars[10] = {
		800.0f, 100.0f, 320.0f, 500.0f, 10.0f, 0.7f, 10.0f, 4.0f, 1.0f, 1.0f
	};
	q1f_buf_t pkt = { 0 };
	int i, f;

	pkt.len = 0;
	buf_write_u8(&pkt, 11);
	buf_write_i32_le(&pkt, 28);
	buf_write_i32_le(&pkt, 1);
	buf_write_cstr(&pkt, "id1");
	buf_write_f32_le(&pkt, 0.0f);
	buf_write_cstr(&pkt, "q1mtl_box");
	for (i = 0; i < 10; ++i) {
		buf_write_f32_le(&pkt, kMoveVars[i]);
	}

	buf_write_u8(&pkt, 32);
	buf_write_u8(&pkt, 0);

	buf_write_u8(&pkt, 9);
	buf_write_cstr(&pkt, "fullserverinfo \"\\map\\q1mtl_box\\*gamedir\\id1\\maxclients\\4\"\n");

	buf_write_u8(&pkt, 46);
	buf_write_u8(&pkt, 0);
	buf_write_u8(&pkt, 0);
	buf_write_u8(&pkt, 0);

	buf_write_u8(&pkt, 45);
	buf_write_u8(&pkt, 0);
	buf_write_cstr(&pkt, "maps/q1mtl_box.bsp");
	buf_write_cstr(&pkt, "*1");
	buf_write_cstr(&pkt, "progs/q1mtl_cube.mdl");
	buf_write_cstr(&pkt, "progs/q1mtl_spr.spr");
	if (beams) {
		buf_write_cstr(&pkt, "progs/bolt2.mdl");
	}
	buf_write_u8(&pkt, 0);
	buf_write_u8(&pkt, 0);

	mvd_write_baseline(&pkt, 40, 2, 0.0f, 0.0f, 0.0f);
	mvd_write_baseline(&pkt, 41, 3, 64.0f, 48.0f, 16.0f);
	mvd_write_baseline(&pkt, 42, 4, 64.0f, -48.0f, 64.0f);

	buf_write_u8(&pkt, 12);
	buf_write_u8(&pkt, 0);
	buf_write_cstr(&pkt, "m");

	buf_write_u8(&pkt, 12);
	buf_write_u8(&pkt, 1);
	buf_write_cstr(&pkt, "aaffmmzzmmffaa");

	if (players == 2) {
		buf_write_u8(&pkt, 40);
		buf_write_u8(&pkt, 1);
		buf_write_i32_le(&pkt, 1002);
		buf_write_cstr(&pkt, "\\name\\second\\team\\red");
	}
	buf_write_u8(&pkt, 40);
	buf_write_u8(&pkt, 0);
	buf_write_i32_le(&pkt, 1001);
	buf_write_cstr(&pkt, "\\name\\q1mtl\\team\\blue\\topcolor\\4\\bottomcolor\\13");

	buf_write_u8(&pkt, 9);
	buf_write_cstr(&pkt, "cmd spawn 1 0\n");

	buf_write_u8(&pkt, 9);
	buf_write_cstr(&pkt, "skins\n");

	mvd_write_packet(out, 0, 6, &pkt);

	pkt.len = 0;
	buf_write_u8(&pkt, 3);
	buf_write_u8(&pkt, 0);
	buf_write_u8(&pkt, 100);
	buf_write_u8(&pkt, 3);
	buf_write_u8(&pkt, 10);
	buf_write_u8(&pkt, 22);
	mvd_write_packet(out, 0, 5, &pkt);

	for (f = 0; f < 300; ++f) {
		uint16_t pflags = 1u | (1u << 1) | (1u << 2) | (1u << 3) | (1u << 4) | (1u << 5) | (1u << 11);
		float yaw = (float)((f * 6) % 360);
		uint8_t mdl_frame = (uint8_t)((f / 10) & 1);

		pkt.len = 0;

		for (i = 0; i < players; ++i) {
			buf_write_u8(&pkt, 42);
			buf_write_u8(&pkt, (uint8_t)i);
			buf_write_u16_le(&pkt, pflags);
			buf_write_u8(&pkt, 0);
			mvd_write_coord(&pkt, -160.0f);
			mvd_write_coord(&pkt, i * 32.0f);
			mvd_write_coord(&pkt, 24.0f);
			mvd_write_angle16(&pkt, 0.0f);
			mvd_write_angle16(&pkt, 0.0f);
			mvd_write_angle16(&pkt, 0.0f);
			buf_write_u8(&pkt, 3);
		}

		buf_write_u8(&pkt, 10);
		buf_write_u8(&pkt, 0);
		mvd_write_angle(&pkt, 0.0f);
		mvd_write_angle(&pkt, 0.0f);
		mvd_write_angle(&pkt, 0.0f);

		buf_write_u8(&pkt, 47);
		mvd_write_packet_ent(&pkt, 40, 2, 0, 0, 0.0f, 0.0f, 0.0f, 0.0f);
		mvd_write_packet_ent(&pkt, 41, 3, mdl_frame, beams && f % 100 >= 25 ? 0 : 64, 64.0f, 48.0f, 16.0f, yaw);
		mvd_write_packet_ent(&pkt, 42, 4, 0, 0, 64.0f, -48.0f, 64.0f, 0.0f);
		buf_write_u16_le(&pkt, 0);

		if (beams) {
			for (int b = 0; b < beams; b++) {
				buf_write_u8(&pkt, 23);
				buf_write_u8(&pkt, 6);
				buf_write_u16_le(&pkt, 2 + b);
				mvd_write_coord(&pkt, -96);
				mvd_write_coord(&pkt, (b - 1) * 32);
				mvd_write_coord(&pkt, 32);
				mvd_write_coord(&pkt, 240);
				mvd_write_coord(&pkt, (b - 1) * 64);
				mvd_write_coord(&pkt, 48);
			}
			buf_write_u8(&pkt, 23);
			buf_write_u8(&pkt, 2);
			buf_write_u8(&pkt, 3);
			mvd_write_coord(&pkt, 240);
			mvd_write_coord(&pkt, 0);
			mvd_write_coord(&pkt, 48);
		}
		else if ((f % 5) == 2) {
			buf_write_u8(&pkt, 23);
			buf_write_u8(&pkt, 3);
			mvd_write_coord(&pkt, 224.0f);
			mvd_write_coord(&pkt, 128.0f);
			mvd_write_coord(&pkt, 48.0f);
		}

		mvd_write_packet(out, (f == 0) ? 0 : 30, 6, &pkt);
	}

	pkt.len = 0;
	buf_write_u8(&pkt, 2);
	buf_write_cstr(&pkt, "EndOfDemo");
	mvd_write_packet(out, 30, 6, &pkt);

	free(pkt.data);
}

static void pak_add_file(q1f_buf_t *pak, q1f_pak_entry_t *entries, size_t *count, size_t max_entries,
                         const char *name, const void *payload, size_t payload_len)
{
	q1f_pak_entry_t *e;
	size_t nlen;

	if (*count >= max_entries) {
		die("too many PAK entries");
	}
	e = &entries[(*count)++];
	memset(e, 0, sizeof(*e));
	nlen = strlen(name);
	if (nlen >= sizeof(e->name)) {
		die("PAK entry name too long");
	}
	memcpy(e->name, name, nlen);
	e->filepos = (uint32_t)pak->len;
	e->filelen = (uint32_t)payload_len;
	buf_write(pak, payload, payload_len);
}

int main(int argc, char **argv)
{
	typedef struct {
		const char *name;
		uint32_t w;
		uint32_t h;
	} menu_pic_spec_t;

	static const menu_pic_spec_t menu_pics[] = {
		{ "gfx/pause.lmp", 128, 32 },
		{ "gfx/loading.lmp", 128, 32 },
		{ "gfx/box_tl.lmp", 16, 16 },
		{ "gfx/box_ml.lmp", 16, 16 },
		{ "gfx/box_bl.lmp", 16, 16 },
		{ "gfx/box_tm.lmp", 16, 16 },
		{ "gfx/box_mm.lmp", 16, 16 },
		{ "gfx/box_mm2.lmp", 16, 16 },
		{ "gfx/box_bm.lmp", 16, 16 },
		{ "gfx/box_tr.lmp", 16, 16 },
		{ "gfx/box_mr.lmp", 16, 16 },
		{ "gfx/box_br.lmp", 16, 16 },
		{ "gfx/ttl_main.lmp", 160, 32 },
		{ "gfx/mainmenu.lmp", 192, 112 },
		{ "gfx/menudot1.lmp", 24, 24 },
		{ "gfx/menudot2.lmp", 24, 24 },
		{ "gfx/menudot3.lmp", 24, 24 },
		{ "gfx/menudot4.lmp", 24, 24 },
		{ "gfx/menudot5.lmp", 24, 24 },
		{ "gfx/menudot6.lmp", 24, 24 },
		{ "gfx/ttl_sgl.lmp", 160, 32 },
		{ "gfx/qplaque.lmp", 32, 128 },
		{ "gfx/sp_menu.lmp", 192, 96 },
		{ "gfx/p_load.lmp", 128, 32 },
		{ "gfx/p_save.lmp", 128, 32 },
		{ "gfx/p_multi.lmp", 160, 32 },
		{ "gfx/ranking.lmp", 160, 32 },
		{ "gfx/complete.lmp", 160, 32 },
		{ "gfx/inter.lmp", 160, 32 },
		{ "gfx/finale.lmp", 160, 32 },
	};
	static const char *const kSkySuffix[6] = { "rt", "bk", "lf", "ft", "up", "dn" };

	char id1_dir[4096];
	char pak_path[4096];
	uint8_t pal[768];
	uint8_t cmap[64 * 256 + 1];
	q1f_buf_t pak = { 0 };
	q1f_buf_t tmp = { 0 };
	q1f_pak_entry_t entries[128];
	size_t count = 0;
	size_t i;
	uint32_t dir_ofs, dir_len;
	FILE *fp;

	if (argc != 2 || !argv[1][0]) {
		fprintf(stderr, "usage: %s <out_basedir>\n", argv[0]);
		return 2;
	}

	if (snprintf(id1_dir, sizeof(id1_dir), "%s/id1", argv[1]) >= (int)sizeof(id1_dir) ||
	    snprintf(pak_path, sizeof(pak_path), "%s/id1/pak0.pak", argv[1]) >= (int)sizeof(pak_path)) {
		die("output path too long");
	}
	make_dir_p(id1_dir);

	buf_write(&pak, "PACK", 4);
	buf_write_u32_le(&pak, 0);
	buf_write_u32_le(&pak, 0);

	build_palette(pal);
	build_colormap(pal, cmap);
	pak_add_file(&pak, entries, &count, 128, "gfx/palette.lmp", pal, sizeof(pal));
	pak_add_file(&pak, entries, &count, 128, "gfx/colormap.lmp", cmap, sizeof(cmap));

	tmp.len = 0;
	build_conback_qpic(&tmp);
	pak_add_file(&pak, entries, &count, 128, "gfx/conback.lmp", tmp.data, tmp.len);

	for (i = 0; i < sizeof(menu_pics) / sizeof(menu_pics[0]); ++i) {
		tmp.len = 0;
		build_menu_qpic(&tmp, menu_pics[i].w, menu_pics[i].h, (uint32_t)(i + 1));
		pak_add_file(&pak, entries, &count, 128, menu_pics[i].name, tmp.data, tmp.len);
	}

	tmp.len = 0;
	build_gfx_wad(&tmp);
	pak_add_file(&pak, entries, &count, 128, "gfx.wad", tmp.data, tmp.len);

	tmp.len = 0;
	build_caustic_tga(&tmp);
	pak_add_file(&pak, entries, &count, 128, "textures/water_caustic.tga", tmp.data, tmp.len);

	tmp.len = 0;
	build_detail_tga(&tmp);
	pak_add_file(&pak, entries, &count, 128, "textures/detail.tga", tmp.data, tmp.len);

	for (i = 0; i < 6; ++i) {
		char sky_path[64];
		snprintf(sky_path, sizeof(sky_path), "env/q1mtlsky%s.tga", kSkySuffix[i]);
		tmp.len = 0;
		build_skybox_face_tga(&tmp, (int)i);
		pak_add_file(&pak, entries, &count, 128, sky_path, tmp.data, tmp.len);
	}

	tmp.len = 0;
	build_bsp_map(&tmp);
	pak_add_file(&pak, entries, &count, 128, "maps/q1mtl_box.bsp", tmp.data, tmp.len);

	tmp.len = 0;
	build_mdl_cube(&tmp);
	pak_add_file(&pak, entries, &count, 128, "progs/q1mtl_cube.mdl", tmp.data, tmp.len);
	pak_add_file(&pak, entries, &count, 128, "progs/bolt2.mdl", tmp.data, tmp.len);

	tmp.len = 0;
	build_spr_icon(&tmp);
	pak_add_file(&pak, entries, &count, 128, "progs/q1mtl_spr.spr", tmp.data, tmp.len);
	pak_add_file(&pak, entries, &count, 128, "progs/s_explod.spr", tmp.data, tmp.len);

	tmp.len = 0;
	build_mvd_demo(&tmp, 2, 0);
	pak_add_file(&pak, entries, &count, 128, "demos/q1multi.mvd", tmp.data, tmp.len);
	pak_add_file(&pak, entries, &count, 128, "q1multi.mvd", tmp.data, tmp.len);
	tmp.len = 0;
	build_mvd_demo(&tmp, 1, 0);
	pak_add_file(&pak, entries, &count, 128, "demos/q1mtl.mvd", tmp.data, tmp.len);
	pak_add_file(&pak, entries, &count, 128, "q1mtl.mvd", tmp.data, tmp.len);

	tmp.len = 0;
	build_mvd_demo(&tmp, 1, 3);
	pak_add_file(&pak, entries, &count, 128, "demos/q1lg.mvd", tmp.data, tmp.len);
	pak_add_file(&pak, entries, &count, 128, "q1lg.mvd", tmp.data, tmp.len);

	dir_ofs = (uint32_t)pak.len;
	dir_len = (uint32_t)(count * 64);
	for (i = 0; i < count; ++i) {
		buf_write(&pak, entries[i].name, 56);
		buf_write_u32_le(&pak, entries[i].filepos);
		buf_write_u32_le(&pak, entries[i].filelen);
	}
	patch_u32_le(pak.data + 4, dir_ofs);
	patch_u32_le(pak.data + 8, dir_len);

	fp = fopen(pak_path, "wb");
	if (!fp) {
		die("failed to open pak0.pak for writing");
	}
	if (fwrite(pak.data, 1, pak.len, fp) != pak.len || fclose(fp) != 0) {
		die("failed to write pak0.pak");
	}

	printf("mkq1fixture OK: %s (%zu entries, %zu bytes)\n", pak_path, count, pak.len);
	free(tmp.data);
	free(pak.data);
	return 0;
}
