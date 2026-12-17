// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ql-on-mac / q4-metal contributors

#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <zlib.h>

typedef struct {
	uint32_t w;
	uint32_t h;
	uint8_t *rgb;
	size_t file_size;
} png_img_t;

static uint32_t read_u32_be(const uint8_t *p)
{
	return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | (uint32_t)p[3];
}

static uint8_t paeth_predictor(int a, int b, int c)
{
	int p = a + b - c;
	int pa = abs(p - a);
	int pb = abs(p - b);
	int pc = abs(p - c);
	if (pa <= pb && pa <= pc) {
		return (uint8_t)a;
	}
	if (pb <= pc) {
		return (uint8_t)b;
	}
	return (uint8_t)c;
}

static int load_png(const char *path, png_img_t *out)
{
	static const uint8_t sig[8] = { 0x89, 'P', 'N', 'G', '\r', '\n', 0x1A, '\n' };
	FILE *fp;
	long fsz;
	uint8_t *filebuf = NULL;
	uint8_t *idat = NULL;
	size_t idat_len = 0, idat_cap = 0;
	uint8_t *raw = NULL;
	uint8_t *prev = NULL;
	uint8_t *row = NULL;
	uint32_t w = 0, h = 0;
	uint8_t bit_depth = 0, color_type = 0, comp = 0, filt = 0, interlace = 0;
	int have_ihdr = 0;
	size_t pos = 8;
	size_t bpp, stride, raw_len;
	z_stream zs;
	int zret;
	uint32_t x, y;

	memset(out, 0, sizeof(*out));
	fp = fopen(path, "rb");
	if (!fp) {
		fprintf(stderr, "pngcheck: cannot open %s\n", path);
		return 0;
	}
	if (fseek(fp, 0, SEEK_END) != 0 || (fsz = ftell(fp)) < 8 || fseek(fp, 0, SEEK_SET) != 0) {
		fclose(fp);
		fprintf(stderr, "pngcheck: invalid file size for %s\n", path);
		return 0;
	}
	filebuf = (uint8_t *)malloc((size_t)fsz);
	if (!filebuf || fread(filebuf, 1, (size_t)fsz, fp) != (size_t)fsz) {
		fclose(fp);
		free(filebuf);
		fprintf(stderr, "pngcheck: failed to read %s\n", path);
		return 0;
	}
	fclose(fp);
	out->file_size = (size_t)fsz;

	if (memcmp(filebuf, sig, 8) != 0) {
		free(filebuf);
		fprintf(stderr, "pngcheck: invalid PNG signature in %s\n", path);
		return 0;
	}

	while (pos + 12 <= (size_t)fsz) {
		uint32_t clen = read_u32_be(filebuf + pos);
		const uint8_t *ctype = filebuf + pos + 4;
		const uint8_t *cdata = filebuf + pos + 8;

		if (pos + 12 + (size_t)clen > (size_t)fsz) {
			fprintf(stderr, "pngcheck: truncated chunk in %s\n", path);
			goto fail;
		}
		if (memcmp(ctype, "IHDR", 4) == 0 && clen == 13) {
			w = read_u32_be(cdata + 0);
			h = read_u32_be(cdata + 4);
			bit_depth = cdata[8];
			color_type = cdata[9];
			comp = cdata[10];
			filt = cdata[11];
			interlace = cdata[12];
			have_ihdr = 1;
		}
		else if (memcmp(ctype, "IDAT", 4) == 0 && clen > 0) {
			if (idat_len + clen > idat_cap) {
				size_t ncap = idat_cap ? idat_cap * 2 : 65536;
				uint8_t *p;
				while (ncap < idat_len + clen) {
					ncap *= 2;
				}
				p = (uint8_t *)realloc(idat, ncap);
				if (!p) {
					goto fail;
				}
				idat = p;
				idat_cap = ncap;
			}
			memcpy(idat + idat_len, cdata, clen);
			idat_len += clen;
		}
		else if (memcmp(ctype, "IEND", 4) == 0) {
			break;
		}
		pos += 12 + (size_t)clen;
	}

	if (!have_ihdr || w == 0 || h == 0 || w > 16384 || h > 16384) {
		fprintf(stderr, "pngcheck: invalid IHDR in %s\n", path);
		goto fail;
	}
	if (bit_depth != 8 || (color_type != 2 && color_type != 6) || comp != 0 || filt != 0 || interlace != 0) {
		fprintf(stderr, "pngcheck: unsupported PNG format depth=%u type=%u interlace=%u in %s\n",
		        bit_depth, color_type, interlace, path);
		goto fail;
	}

	bpp = (color_type == 2) ? 3u : 4u;
	stride = (size_t)w * bpp;
	raw_len = (stride + 1) * (size_t)h;
	raw = (uint8_t *)malloc(raw_len);
	prev = (uint8_t *)calloc(stride, 1);
	row = (uint8_t *)malloc(stride);
	out->rgb = (uint8_t *)malloc((size_t)w * (size_t)h * 3u);
	if (!raw || !prev || !row || !out->rgb) {
		fprintf(stderr, "pngcheck: out of memory decoding %s\n", path);
		goto fail;
	}

	memset(&zs, 0, sizeof(zs));
	if (inflateInit(&zs) != Z_OK) {
		fprintf(stderr, "pngcheck: inflateInit failed\n");
		goto fail;
	}
	zs.next_in = idat;
	zs.avail_in = (uInt)idat_len;
	zs.next_out = raw;
	zs.avail_out = (uInt)raw_len;
	zret = inflate(&zs, Z_FINISH);
	inflateEnd(&zs);
	if ((zret != Z_STREAM_END && zret != Z_OK) || zs.total_out < raw_len) {
		fprintf(stderr, "pngcheck: zlib inflate failed (%d, got %lu/%zu) in %s\n",
		        zret, (unsigned long)zs.total_out, raw_len, path);
		goto fail;
	}

	for (y = 0; y < h; ++y) {
		const uint8_t *src = raw + (size_t)y * (stride + 1);
		uint8_t ftype = src[0];
		size_t i;

		memcpy(row, src + 1, stride);
		if (ftype == 1) {
			for (i = bpp; i < stride; ++i) {
				row[i] = (uint8_t)(row[i] + row[i - bpp]);
			}
		}
		else if (ftype == 2) {
			for (i = 0; i < stride; ++i) {
				row[i] = (uint8_t)(row[i] + prev[i]);
			}
		}
		else if (ftype == 3) {
			for (i = 0; i < stride; ++i) {
				int a = (i >= bpp) ? row[i - bpp] : 0;
				row[i] = (uint8_t)(row[i] + ((a + (int)prev[i]) >> 1));
			}
		}
		else if (ftype == 4) {
			for (i = 0; i < stride; ++i) {
				int a = (i >= bpp) ? row[i - bpp] : 0;
				int b = prev[i];
				int c = (i >= bpp) ? prev[i - bpp] : 0;
				row[i] = (uint8_t)(row[i] + paeth_predictor(a, b, c));
			}
		}
		else if (ftype != 0) {
			fprintf(stderr, "pngcheck: unsupported PNG filter %u in %s\n", ftype, path);
			goto fail;
		}

		for (x = 0; x < w; ++x) {
			size_t d = ((size_t)y * (size_t)w + (size_t)x) * 3u;
			size_t s = (size_t)x * bpp;
			out->rgb[d + 0] = row[s + 0];
			out->rgb[d + 1] = row[s + 1];
			out->rgb[d + 2] = row[s + 2];
		}
		memcpy(prev, row, stride);
	}

	out->w = w;
	out->h = h;
	free(row);
	free(prev);
	free(raw);
	free(idat);
	free(filebuf);
	return 1;

fail:
	free(out->rgb);
	out->rgb = NULL;
	free(row);
	free(prev);
	free(raw);
	free(idat);
	free(filebuf);
	return 0;
}

static double pixel_luma(const uint8_t *rgb)
{
	return 0.299 * (double)rgb[0] + 0.587 * (double)rgb[1] + 0.114 * (double)rgb[2];
}

int main(int argc, char **argv)
{
	const char *path = NULL;
	const char *diff_path = NULL;
	int check_size = 0;
	uint32_t want_w = 0, want_h = 0;
	int check_rgb = 0;
	int check_mean_rgb = 0;
	int want_r = 0, want_g = 0, want_b = 0;
	int rgb_tol = 1;
	int use_region = 0;
	uint32_t rx = 0, ry = 0, rw = 0, rh = 0;
	int use_region_frac = 0;
	double fx0 = 0.0, fy0 = 0.0, fx1 = 1.0, fy1 = 1.0;
	int check_nonblank = 0;
	double min_nonblack_frac = 0.05;
	int check_min_mean = 0, check_max_mean = 0, check_min_std = 0, check_max_std = 0, check_min_unique = 0;
	double min_mean = 0.0, max_mean = 255.0, min_std = 0.0, max_std = 255.0;
	uint32_t min_unique = 0;
	int check_checker = 0;
	uint32_t min_checker_edges = 120;
	double min_checker_contrast = 40.0;
	double min_diff_frac = 0.02;
	int have_min_diff = 0;
	int check_max_mae = 0;
	double max_mae = 0.0;
	int check_min_psnr = 0;
	double min_psnr = 0.0;
	int check_min_corr = 0;
	double min_corr = -1.0;
	int check_mirror_sym_corr = 0;
	double min_mirror_sym_corr = 0.0;
	int check_mirror_sym_mae = 0;
	double max_mirror_sym_mae = 255.0;
	int check_gradient = 0;
	int gradient_dir = 0;
	double min_gradient_delta = 10.0;
	png_img_t img = { 0 };
	png_img_t other = { 0 };
	int i;
	uint32_t x, y, x0, y0, x1, y1;
	uint64_t total_px = 0, nonblack_px = 0, bad_rgb_px = 0;
	int max_rgb_err = 0;
	double sum_luma = 0.0, sum_luma_sq = 0.0;
	double sum_r = 0.0, sum_g = 0.0, sum_b = 0.0;
	double mean_r = 0.0, mean_g = 0.0, mean_b = 0.0;
	double mean_luma, var_luma, std_luma, nonblack_frac;
	uint8_t seen_color[4096];
	uint32_t unique_colors = 0;
	uint32_t best_checker = 0, best_step = 0;
	double diff_frac = 0.0;
	double mae = 0.0;
	double psnr = 0.0;
	double corr = 0.0;
	double sym_corr = 0.0;
	double sym_mae = 0.0;
	double grad_bands[4] = { 0.0, 0.0, 0.0, 0.0 };
	double grad_delta = 0.0;

	for (i = 1; i < argc; ++i) {
		if (strcmp(argv[i], "--expect-size") == 0 && i + 1 < argc) {
			if (sscanf(argv[++i], "%ux%u", &want_w, &want_h) != 2) {
				fprintf(stderr, "pngcheck: bad --expect-size\n");
				return 2;
			}
			check_size = 1;
		}
		else if (strcmp(argv[i], "--expect-rgb") == 0 && i + 1 < argc) {
			if (sscanf(argv[++i], "%d,%d,%d", &want_r, &want_g, &want_b) != 3) {
				fprintf(stderr, "pngcheck: bad --expect-rgb\n");
				return 2;
			}
			check_rgb = 1;
		}
		else if (strcmp(argv[i], "--expect-mean-rgb") == 0 && i + 1 < argc) {
			if (sscanf(argv[++i], "%d,%d,%d", &want_r, &want_g, &want_b) != 3) {
				fprintf(stderr, "pngcheck: bad --expect-mean-rgb\n");
				return 2;
			}
			check_mean_rgb = 1;
		}
		else if (strcmp(argv[i], "--tol") == 0 && i + 1 < argc) {
			rgb_tol = atoi(argv[++i]);
		}
		else if (strcmp(argv[i], "--region") == 0 && i + 1 < argc) {
			if (sscanf(argv[++i], "%u,%u,%u,%u", &rx, &ry, &rw, &rh) != 4) {
				fprintf(stderr, "pngcheck: bad --region\n");
				return 2;
			}
			use_region = 1;
		}
		else if (strcmp(argv[i], "--region-frac") == 0 && i + 1 < argc) {
			if (sscanf(argv[++i], "%lf,%lf,%lf,%lf", &fx0, &fy0, &fx1, &fy1) != 4) {
				fprintf(stderr, "pngcheck: bad --region-frac\n");
				return 2;
			}
			use_region_frac = 1;
		}
		else if (strcmp(argv[i], "--nonblank") == 0) {
			check_nonblank = 1;
		}
		else if (strcmp(argv[i], "--min-nonblack-frac") == 0 && i + 1 < argc) {
			check_nonblank = 1;
			min_nonblack_frac = atof(argv[++i]);
		}
		else if (strcmp(argv[i], "--min-mean") == 0 && i + 1 < argc) {
			check_min_mean = 1;
			min_mean = atof(argv[++i]);
		}
		else if (strcmp(argv[i], "--max-mean") == 0 && i + 1 < argc) {
			check_max_mean = 1;
			max_mean = atof(argv[++i]);
		}
		else if (strcmp(argv[i], "--min-stddev") == 0 && i + 1 < argc) {
			check_min_std = 1;
			min_std = atof(argv[++i]);
		}
		else if (strcmp(argv[i], "--max-stddev") == 0 && i + 1 < argc) {
			check_max_std = 1;
			max_std = atof(argv[++i]);
		}
		else if (strcmp(argv[i], "--min-unique") == 0 && i + 1 < argc) {
			check_min_unique = 1;
			min_unique = (uint32_t)strtoul(argv[++i], NULL, 10);
		}
		else if (strcmp(argv[i], "--checker") == 0) {
			check_checker = 1;
		}
		else if (strcmp(argv[i], "--min-checker-edges") == 0 && i + 1 < argc) {
			check_checker = 1;
			min_checker_edges = (uint32_t)strtoul(argv[++i], NULL, 10);
		}
		else if (strcmp(argv[i], "--min-checker-contrast") == 0 && i + 1 < argc) {
			check_checker = 1;
			min_checker_contrast = atof(argv[++i]);
		}
		else if (strcmp(argv[i], "--diff-from") == 0 && i + 1 < argc) {
			diff_path = argv[++i];
		}
		else if (strcmp(argv[i], "--min-diff-frac") == 0 && i + 1 < argc) {
			have_min_diff = 1;
			min_diff_frac = atof(argv[++i]);
		}
		else if (strcmp(argv[i], "--max-mae") == 0 && i + 1 < argc) {
			check_max_mae = 1;
			max_mae = atof(argv[++i]);
		}
		else if (strcmp(argv[i], "--min-psnr") == 0 && i + 1 < argc) {
			check_min_psnr = 1;
			min_psnr = atof(argv[++i]);
		}
		else if (strcmp(argv[i], "--min-corr") == 0 && i + 1 < argc) {
			check_min_corr = 1;
			min_corr = atof(argv[++i]);
		}
		else if (strcmp(argv[i], "--mirror-sym-corr") == 0 && i + 1 < argc) {
			check_mirror_sym_corr = 1;
			min_mirror_sym_corr = atof(argv[++i]);
		}
		else if (strcmp(argv[i], "--mirror-sym-max-mae") == 0 && i + 1 < argc) {
			check_mirror_sym_mae = 1;
			max_mirror_sym_mae = atof(argv[++i]);
		}
		else if (strcmp(argv[i], "--luma-gradient") == 0 && i + 1 < argc) {
			const char *dir = argv[++i];
			check_gradient = 1;
			if (strcmp(dir, "up") == 0) gradient_dir = 1;
			else if (strcmp(dir, "down") == 0) gradient_dir = 2;
			else if (strcmp(dir, "left") == 0) gradient_dir = 3;
			else if (strcmp(dir, "right") == 0) gradient_dir = 4;
			else {
				fprintf(stderr, "pngcheck: bad --luma-gradient %s (expect up|down|left|right)\n", dir);
				return 2;
			}
		}
		else if (strcmp(argv[i], "--min-gradient-delta") == 0 && i + 1 < argc) {
			min_gradient_delta = atof(argv[++i]);
		}
		else if (argv[i][0] != '-' && !path) {
			path = argv[i];
		}
		else {
			fprintf(stderr, "pngcheck: unknown option %s\n", argv[i]);
			return 2;
		}
	}

	if (!path) {
		fprintf(stderr, "usage: %s <file.png> [options]\n", argv[0]);
		return 2;
	}

	if (!load_png(path, &img)) {
		return 1;
	}

	if (check_size && (img.w != want_w || img.h != want_h)) {
		fprintf(stderr, "pngcheck: PNG dimensions %ux%u != expected %ux%u\n", img.w, img.h, want_w, want_h);
		free(img.rgb);
		return 1;
	}

	x0 = 0;
	y0 = 0;
	x1 = img.w;
	y1 = img.h;
	if (use_region) {
		x0 = rx < img.w ? rx : img.w;
		y0 = ry < img.h ? ry : img.h;
		x1 = (rx + rw <= img.w) ? (rx + rw) : img.w;
		y1 = (ry + rh <= img.h) ? (ry + rh) : img.h;
	}
	else if (use_region_frac) {
		if (fx0 < 0.0) fx0 = 0.0;
		if (fy0 < 0.0) fy0 = 0.0;
		if (fx1 > 1.0) fx1 = 1.0;
		if (fy1 > 1.0) fy1 = 1.0;
		x0 = (uint32_t)(fx0 * (double)img.w);
		y0 = (uint32_t)(fy0 * (double)img.h);
		x1 = (uint32_t)(fx1 * (double)img.w);
		y1 = (uint32_t)(fy1 * (double)img.h);
	}
	if (x1 <= x0 || y1 <= y0) {
		fprintf(stderr, "pngcheck: empty inspection region\n");
		free(img.rgb);
		return 1;
	}

	memset(seen_color, 0, sizeof(seen_color));
	for (y = y0; y < y1; ++y) {
		for (x = x0; x < x1; ++x) {
			const uint8_t *px = img.rgb + ((size_t)y * (size_t)img.w + (size_t)x) * 3u;
			int r = px[0], g = px[1], b = px[2];
			double luma = pixel_luma(px);
			uint32_t qkey = (uint32_t)(((r >> 3) << 10) | ((g >> 3) << 5) | (b >> 3));

			total_px++;
			if (r > 4 || g > 4 || b > 4) {
				nonblack_px++;
			}
			sum_luma += luma;
			sum_luma_sq += luma * luma;
			sum_r += (double)r;
			sum_g += (double)g;
			sum_b += (double)b;
			if ((seen_color[qkey >> 3] & (uint8_t)(1u << (qkey & 7u))) == 0) {
				seen_color[qkey >> 3] |= (uint8_t)(1u << (qkey & 7u));
				unique_colors++;
			}
			if (check_rgb) {
				int er = abs(r - want_r);
				int eg = abs(g - want_g);
				int eb = abs(b - want_b);
				int e = er > eg ? (er > eb ? er : eb) : (eg > eb ? eg : eb);
				if (e > max_rgb_err) {
					max_rgb_err = e;
				}
				if (e > rgb_tol) {
					bad_rgb_px++;
				}
			}
		}
	}

	mean_luma = sum_luma / (double)total_px;
	mean_r = sum_r / (double)total_px;
	mean_g = sum_g / (double)total_px;
	mean_b = sum_b / (double)total_px;
	var_luma = (sum_luma_sq / (double)total_px) - (mean_luma * mean_luma);
	if (var_luma < 0.0) {
		var_luma = 0.0;
	}
	std_luma = sqrt(var_luma);
	nonblack_frac = (double)nonblack_px / (double)total_px;

	if (check_rgb && bad_rgb_px > 0) {
		fprintf(stderr, "pngcheck: RGB mismatch %llu/%llu pixels differ from (%d,%d,%d) tol=%d max_err=%d\n",
		        (unsigned long long)bad_rgb_px, (unsigned long long)total_px,
		        want_r, want_g, want_b, rgb_tol, max_rgb_err);
		free(img.rgb);
		return 1;
	}

	if (check_mean_rgb) {
		double er = fabs(mean_r - (double)want_r);
		double eg = fabs(mean_g - (double)want_g);
		double eb = fabs(mean_b - (double)want_b);
		if (er > (double)rgb_tol || eg > (double)rgb_tol || eb > (double)rgb_tol) {
			fprintf(stderr, "pngcheck: mean RGB (%.1f,%.1f,%.1f) differs from (%d,%d,%d) tol=%d\n",
			        mean_r, mean_g, mean_b, want_r, want_g, want_b, rgb_tol);
			free(img.rgb);
			return 1;
		}
	}

	if (check_nonblank && nonblack_frac < min_nonblack_frac) {
		fprintf(stderr, "pngcheck: PNG mostly blank/black (nonblack=%.4f < %.4f, mean=%.2f)\n",
		        nonblack_frac, min_nonblack_frac, mean_luma);
		free(img.rgb);
		return 1;
	}

	if (check_min_mean && mean_luma < min_mean) {
		fprintf(stderr, "pngcheck: mean luma %.2f < %.2f\n", mean_luma, min_mean);
		free(img.rgb);
		return 1;
	}
	if (check_max_mean && mean_luma > max_mean) {
		fprintf(stderr, "pngcheck: mean luma %.2f > %.2f\n", mean_luma, max_mean);
		free(img.rgb);
		return 1;
	}
	if (check_min_std && std_luma < min_std) {
		fprintf(stderr, "pngcheck: luma stddev %.2f < %.2f\n", std_luma, min_std);
		free(img.rgb);
		return 1;
	}
	if (check_max_std && std_luma > max_std) {
		fprintf(stderr, "pngcheck: luma stddev %.2f > %.2f\n", std_luma, max_std);
		free(img.rgb);
		return 1;
	}
	if (check_min_unique && unique_colors < min_unique) {
		fprintf(stderr, "pngcheck: unique quantized colors %u < %u\n", unique_colors, min_unique);
		free(img.rgb);
		return 1;
	}

	if (check_checker) {
		uint32_t step;
		for (step = 1; step <= 4; ++step) {
			uint32_t h_osc = 0, v_osc = 0;
			uint32_t score;
			if (x1 - x0 > 2 * step) {
				for (y = y0; y < y1; ++y) {
					for (x = x0; x + 2 * step < x1; ++x) {
						double l0 = pixel_luma(img.rgb + ((size_t)y * img.w + x) * 3u);
						double l1 = pixel_luma(img.rgb + ((size_t)y * img.w + x + step) * 3u);
						double l2 = pixel_luma(img.rgb + ((size_t)y * img.w + x + 2 * step) * 3u);
						double d0 = l1 - l0;
						double d1 = l1 - l2;
						if ((d0 >= min_checker_contrast && d1 >= min_checker_contrast) ||
						    (d0 <= -min_checker_contrast && d1 <= -min_checker_contrast)) {
							h_osc++;
						}
					}
				}
			}
			if (y1 - y0 > 2 * step) {
				for (y = y0; y + 2 * step < y1; ++y) {
					for (x = x0; x < x1; ++x) {
						double l0 = pixel_luma(img.rgb + ((size_t)y * img.w + x) * 3u);
						double l1 = pixel_luma(img.rgb + ((size_t)(y + step) * img.w + x) * 3u);
						double l2 = pixel_luma(img.rgb + ((size_t)(y + 2 * step) * img.w + x) * 3u);
						double d0 = l1 - l0;
						double d1 = l1 - l2;
						if ((d0 >= min_checker_contrast && d1 >= min_checker_contrast) ||
						    (d0 <= -min_checker_contrast && d1 <= -min_checker_contrast)) {
							v_osc++;
						}
					}
				}
			}
			score = h_osc < v_osc ? h_osc : v_osc;
			if (score > best_checker) {
				best_checker = score;
				best_step = step;
			}
		}
		if (best_checker < min_checker_edges) {
			fprintf(stderr, "pngcheck: checker pattern missing (min(h,v)_osc=%u < %u, best_step=%u, contrast>=%.1f)\n",
			        best_checker, min_checker_edges, best_step, min_checker_contrast);
			free(img.rgb);
			return 1;
		}
	}

	if (diff_path) {
		uint64_t diff_px = 0;
		uint64_t sum_abs_diff = 0;
		double sum_sq_diff = 0.0;
		double sum_a = 0.0, sum_b = 0.0;
		double sum_aa = 0.0, sum_bb = 0.0, sum_ab = 0.0;
		double n_chan = 3.0 * (double)total_px;
		double mse, var_a, var_b, denom;
		int any_parity_check = check_max_mae || check_min_psnr || check_min_corr;

		if (!load_png(diff_path, &other)) {
			free(img.rgb);
			return 1;
		}
		if (other.w != img.w || other.h != img.h) {
			fprintf(stderr, "pngcheck: diff size mismatch %ux%u vs %ux%u\n", img.w, img.h, other.w, other.h);
			free(other.rgb);
			free(img.rgb);
			return 1;
		}
		for (y = y0; y < y1; ++y) {
			for (x = x0; x < x1; ++x) {
				size_t off = ((size_t)y * img.w + x) * 3u;
				int a0 = (int)img.rgb[off + 0], b0 = (int)other.rgb[off + 0];
				int a1 = (int)img.rgb[off + 1], b1 = (int)other.rgb[off + 1];
				int a2 = (int)img.rgb[off + 2], b2 = (int)other.rgb[off + 2];
				int dr = abs(a0 - b0);
				int dg = abs(a1 - b1);
				int db = abs(a2 - b2);
				sum_abs_diff += (uint64_t)(dr + dg + db);
				sum_sq_diff += (double)(dr * dr + dg * dg + db * db);
				sum_a += (double)(a0 + a1 + a2);
				sum_b += (double)(b0 + b1 + b2);
				sum_aa += (double)(a0 * a0 + a1 * a1 + a2 * a2);
				sum_bb += (double)(b0 * b0 + b1 * b1 + b2 * b2);
				sum_ab += (double)(a0 * b0 + a1 * b1 + a2 * b2);
				if (dr > 8 || dg > 8 || db > 8) {
					diff_px++;
				}
			}
		}
		free(other.rgb);
		diff_frac = (double)diff_px / (double)total_px;
		mae = (double)sum_abs_diff / n_chan;
		mse = sum_sq_diff / n_chan;
		psnr = (mse <= 0.0) ? INFINITY : (10.0 * log10((255.0 * 255.0) / mse));
		var_a = n_chan * sum_aa - sum_a * sum_a;
		var_b = n_chan * sum_bb - sum_b * sum_b;
		if (var_a > 1e-9 && var_b > 1e-9) {
			denom = sqrt(var_a * var_b);
			corr = (n_chan * sum_ab - sum_a * sum_b) / denom;
			if (corr > 1.0) corr = 1.0;
			if (corr < -1.0) corr = -1.0;
		}
		else {
			corr = (mse <= 0.0) ? 1.0 : 0.0;
		}
		if ((have_min_diff || !any_parity_check) && diff_frac < min_diff_frac) {
			fprintf(stderr, "pngcheck: image too similar to %s (diff_frac=%.4f < %.4f, mae=%.4f, psnr=%.2f, corr=%.4f)\n",
			        diff_path, diff_frac, min_diff_frac, mae, psnr, corr);
			free(img.rgb);
			return 1;
		}
		if (check_max_mae && mae > max_mae) {
			fprintf(stderr, "pngcheck: MAE vs %s too high (mae=%.4f > %.4f, psnr=%.2f, corr=%.4f, diff_frac=%.4f)\n",
			        diff_path, mae, max_mae, psnr, corr, diff_frac);
			free(img.rgb);
			return 1;
		}
		if (check_min_psnr && psnr < min_psnr) {
			fprintf(stderr, "pngcheck: PSNR vs %s too low (psnr=%.2f < %.2f dB, mae=%.4f, corr=%.4f)\n",
			        diff_path, psnr, min_psnr, mae, corr);
			free(img.rgb);
			return 1;
		}
		if (check_min_corr && corr < min_corr) {
			fprintf(stderr, "pngcheck: correlation vs %s too low (corr=%.4f < %.4f, mae=%.4f, psnr=%.2f)\n",
			        diff_path, corr, min_corr, mae, psnr);
			free(img.rgb);
			return 1;
		}
	}

	if (check_mirror_sym_corr || check_mirror_sym_mae) {
		uint32_t rw_loc = x1 - x0;
		uint32_t half_w = rw_loc / 2u;
		uint64_t sym_px = 0;
		uint64_t sym_abs = 0;
		double s_a = 0.0, s_b = 0.0, s_aa = 0.0, s_bb = 0.0, s_ab = 0.0;
		if (half_w == 0u) {
			fprintf(stderr, "pngcheck: mirror symmetry region too narrow\n");
			free(img.rgb);
			return 1;
		}
		for (y = y0; y < y1; ++y) {
			for (x = 0; x < half_w; ++x) {
				size_t off_l = ((size_t)y * img.w + (size_t)(x0 + x)) * 3u;
				size_t off_r = ((size_t)y * img.w + (size_t)(x1 - 1u - x)) * 3u;
				int c;
				for (c = 0; c < 3; ++c) {
					int a = (int)img.rgb[off_l + (size_t)c];
					int b = (int)img.rgb[off_r + (size_t)c];
					sym_abs += (uint64_t)abs(a - b);
					s_a += (double)a;
					s_b += (double)b;
					s_aa += (double)(a * a);
					s_bb += (double)(b * b);
					s_ab += (double)(a * b);
				}
				sym_px++;
			}
		}
		{
			double n_c = 3.0 * (double)sym_px;
			double va = n_c * s_aa - s_a * s_a;
			double vb = n_c * s_bb - s_b * s_b;
			sym_mae = (double)sym_abs / n_c;
			if (va > 1e-9 && vb > 1e-9) {
				sym_corr = (n_c * s_ab - s_a * s_b) / sqrt(va * vb);
				if (sym_corr > 1.0) sym_corr = 1.0;
				if (sym_corr < -1.0) sym_corr = -1.0;
			} else {
				sym_corr = (sym_abs == 0u) ? 1.0 : 0.0;
			}
		}
		if (check_mirror_sym_corr && sym_corr < min_mirror_sym_corr) {
			fprintf(stderr, "pngcheck: mirror symmetry corr %.4f < %.4f (sym_mae=%.2f)\n",
			        sym_corr, min_mirror_sym_corr, sym_mae);
			free(img.rgb);
			return 1;
		}
		if (check_mirror_sym_mae && sym_mae > max_mirror_sym_mae) {
			fprintf(stderr, "pngcheck: mirror symmetry MAE %.2f > %.2f (sym_corr=%.4f)\n",
			        sym_mae, max_mirror_sym_mae, sym_corr);
			free(img.rgb);
			return 1;
		}
	}

	if (check_gradient) {
		double bsum[4] = { 0.0, 0.0, 0.0, 0.0 };
		uint64_t bcnt[4] = { 0, 0, 0, 0 };
		uint32_t span = (gradient_dir == 1 || gradient_dir == 2) ? (y1 - y0) : (x1 - x0);
		if (span < 4u) {
			fprintf(stderr, "pngcheck: gradient region too small\n");
			free(img.rgb);
			return 1;
		}
		for (y = y0; y < y1; ++y) {
			for (x = x0; x < x1; ++x) {
				uint32_t rel = 0u;
				uint32_t b;
				if (gradient_dir == 1) rel = (y1 - 1u) - y;
				else if (gradient_dir == 2) rel = y - y0;
				else if (gradient_dir == 3) rel = (x1 - 1u) - x;
				else rel = x - x0;
				b = (uint32_t)(((uint64_t)rel * 4u) / (uint64_t)span);
				if (b > 3u) b = 3u;
				bsum[b] += pixel_luma(img.rgb + ((size_t)y * img.w + x) * 3u);
				bcnt[b]++;
			}
		}
		for (i = 0; i < 4; ++i) {
			grad_bands[i] = bcnt[i] > 0u ? (bsum[i] / (double)bcnt[i]) : 0.0;
		}
		grad_delta = grad_bands[3] - grad_bands[0];
		if (grad_delta < min_gradient_delta
				|| grad_bands[1] + 1.5 < grad_bands[0]
				|| grad_bands[2] + 1.5 < grad_bands[1]
				|| grad_bands[3] + 1.5 < grad_bands[2]
				|| grad_bands[2] <= grad_bands[0]
				|| grad_bands[3] <= grad_bands[1]) {
			fprintf(stderr, "pngcheck: luma gradient failed (bands=[%.1f,%.1f,%.1f,%.1f] delta=%.1f < %.1f)\n",
			        grad_bands[0], grad_bands[1], grad_bands[2], grad_bands[3], grad_delta, min_gradient_delta);
			free(img.rgb);
			return 1;
		}
	}

	printf("pngcheck OK: %s %ux%u region=%u,%u,%u,%u nonblack=%.3f mean=%.1f mean_rgb=(%.1f,%.1f,%.1f) std=%.1f unique=%u",
	       path, img.w, img.h, x0, y0, x1 - x0, y1 - y0, nonblack_frac, mean_luma, mean_r, mean_g, mean_b, std_luma, unique_colors);
	if (check_rgb) {
		printf(" rgb=(%d,%d,%d) max_err=%d", want_r, want_g, want_b, max_rgb_err);
	}
	if (check_checker) {
		printf(" checker=%u(step=%u)", best_checker, best_step);
	}
	if (diff_path) {
		printf(" diff=%.3f mae=%.4f psnr=%.2f corr=%.4f", diff_frac, mae, psnr, corr);
	}
	if (check_mirror_sym_corr || check_mirror_sym_mae) {
		printf(" sym_corr=%.4f sym_mae=%.2f", sym_corr, sym_mae);
	}
	if (check_gradient) {
		printf(" grad=[%.1f,%.1f,%.1f,%.1f](delta=%.1f)", grad_bands[0], grad_bands[1], grad_bands[2], grad_bands[3], grad_delta);
	}
	printf(" (%zu bytes)\n", img.file_size);

	free(img.rgb);
	return 0;
}
