/*
Copyright (C) 2026 QL on Mac contributors

This program is free software; you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation; either version 2 of the License, or
(at your option) any later version.
*/

#include "q2m_cmd.h"

#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "init_size.h"
#include "layer_geom.h"

static struct { int integer; } bloom, warp, fog, *gl_bloom = &bloom, *gl_waterwarp = &warp, *gl_fog = &fog;
#include "tiers.h"

static unsigned waits, requests;
static q2m_variant_cfg_t last;

int q2m_device_samples(void) { return 1; }
void q2m_pso_wait_async(void) { waits++; }

void q2m_pso_precreate(const q2m_variant_cfg_t *cfg, bool async)
{
    assert(async);
    requests++;
    last = *cfg;
}

static void test_post_tiers(void)
{
    bloom.integer = 1;
    precreate_post_tier();
    assert(requests == 1 && last.bloom && !last.fog);
    bloom.integer = 2;
    precreate_post_tier();
    assert(waits == 1 && requests == 1);
    bloom.integer = 0;
    fog.integer = 1;
    precreate_fog_tier();
    assert(requests == 2 && !last.bloom && last.fog);
    bloom.integer = 1;
    precreate_post_tier();
    assert(requests == 3 && last.bloom && last.fog);
    warp.integer = 1;
    precreate_post_tier();
    warp.integer = 2;
    precreate_post_tier();
    assert(waits == 3 && requests == 3);
}

static unsigned errors;
static char diagnostic[512];

static void capture(bool error, const char *message)
{
    if (error) {
        errors++;
        snprintf(diagnostic, sizeof(diagnostic), "%s", message);
    }
}

static bool query_buf(void *ctx, uint32_t id, q2m_buf_info_t *info)
{
    (void)ctx;
    *info = (q2m_buf_info_t){ .allocated = true, .size = 256 };
    return id == 1;
}

static void expect(const char *reason)
{
    q2m_res_query_t resources = { .query_buf = query_buf };
    q2m_validate_result_t result;
    errors = 0;
    diagnostic[0] = 0;
    q2m_cmd_validate_frame(q2m_cmd_frame_end(), &resources, &result);
    if (result.invalid != (reason != NULL) || errors != result.invalid ||
        (reason && (!strstr(diagnostic, reason) || !strchr(diagnostic, '\n')))) {
        fprintf(stderr, "expected %s, invalid=%llu errors=%u %s\n",
                reason ? reason : "valid", (unsigned long long)result.invalid, errors, diagnostic);
        exit(EXIT_FAILURE);
    }
    q2m_cmd_frame_begin();
}

static void md5(uint32_t bytes, uint32_t weights, uint32_t jointnums, const char *reason)
{
    uint8_t uniforms[Q2M_UNIFORM_BLOCK_BYTES] = { 0 };
    memcpy(uniforms + Q2M_UBO_WEIGHT_OFS, &weights, sizeof(weights));
    memcpy(uniforms + Q2M_UBO_JOINTNUM_OFS, &jointnums, sizeof(jointnums));
    q2m_cmd_set_uniforms(uniforms, sizeof(uniforms));
    q2m_cmd_set_layout(Q2M_LAYOUT_MD5, Q2M_VS_MD5);
    q2m_cmd_bind_stream_static(0, 1, 0, 3);
    q2m_cmd_bind_stream_static(1, 1, 24, 3);
    q2m_cmd_bind_md5_joints(q2m_cmd_copy_to_ring(NULL, bytes, 16), bytes, 5);
    q2m_draw_arrays(Q2M_PRIM_TRIANGLES, 0, 3);
    expect(reason);
}

static void test_layer_geometry(void)
{
    int dummy_layer = 1;
    int w = -1, h = -1;
    uint32_t lw = 0, lh = 0;
    double scale = 0.0;

    q2m_initial_size(&dummy_layer, 0, 0, &w, &h);
    assert(w == 0 && h == 0);
    q2m_initial_size(&dummy_layer, 1920, 1080, &w, &h);
    assert(w == 0 && h == 0);
    q2m_initial_size(NULL, 0, 0, &w, &h);
    assert(w == 640 && h == 480);
    q2m_initial_size(NULL, 1280, 720, &w, &h);
    assert(w == 1280 && h == 720);

    assert(q2m_resolve_layer_size(2560.0, 1440.0, 1280.0, 720.0, 2.0, &lw, &lh));
    assert(lw == 2560u && lh == 1440u);
    assert(q2m_resolve_layer_size(0.0, 0.0, 1280.0, 720.0, 2.0, &lw, &lh));
    assert(lw == 2560u && lh == 1440u);
    assert(q2m_resolve_layer_size(0.0, 0.0, 1280.0, 720.0, 0.0, &lw, &lh));
    assert(lw == 1280u && lh == 720u);
    assert(!q2m_resolve_layer_size(0.0, 0.0, 0.0, 0.0, 2.0, &lw, &lh));
    assert(!q2m_resolve_layer_size(NAN, 1440.0, 0.0, 0.0, 2.0, &lw, &lh));
    assert(!q2m_resolve_layer_size(32768.0, 1440.0, 0.0, 0.0, 2.0, &lw, &lh));

    assert(!q2m_layer_needs_sync(2560u, 1440u, 2560.0, 1440.0, 720.0, 2.0, &scale));
    assert(fabs(scale - 2.0) < 0.001);
    assert(q2m_layer_needs_sync(2560u, 1440u, 640.0, 480.0, 720.0, 480.0 / 720.0, &scale));
    assert(fabs(scale - 2.0) < 0.001);
    assert(q2m_layer_needs_sync(2560u, 1440u, 2560.0, 1440.0, 720.0, 1.0, &scale));
    assert(fabs(scale - 2.0) < 0.001);
    assert(q2m_layer_needs_sync(1280u, 720u, 1280.0, 720.0, 0.0, 0.0, &scale));
    assert(fabs(scale - 1.0) < 0.001);
    assert(!q2m_layer_needs_sync(1280u, 720u, 1280.0, 720.0, 0.0, 2.0, &scale));
    assert(fabs(scale - 2.0) < 0.001);
}

static void test_blur_table(void)
{
    const struct { float sigma; int count; } cases[] = {
        { 0.0f, 1 }, { 0.5f, 2 }, { 2.0f, 3 }, { 100.0f, 26 },
    };
    for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
        q2m_blur_table_t table;
        q2m_blur_table_build(&table, cases[i].sigma);
        assert(table.count == cases[i].count && table.offsets[0] == 0.0f);
        float sum = table.weights[0];
        for (int j = 1; j < table.count; j++) {
            assert(table.offsets[j] > table.offsets[j - 1] && table.weights[j] < 2.0f * table.weights[j - 1]);
            sum += 2.0f * table.weights[j];
        }
        assert(fabsf(sum - 1.0f) < 1e-4f);
    }
}

int main(void)
{
    test_post_tiers();
    test_layer_geometry();
    test_blur_table();

    q2m_set_log_fn(capture);
    q2m_cmd_init(1);
    q2m_cmd_frame_begin();
    q2m_occlusion_begin(Q2M_MAX_FLARE_QUERIES - 1);
    q2m_occlusion_end(Q2M_MAX_FLARE_QUERIES - 1);
    expect(NULL);
    q2m_occlusion_begin(0);
    q2m_occlusion_begin(1);
    q2m_occlusion_end(1);
    expect("nested occlusion_begin");
    q2m_occlusion_end(0);
    expect("unmatched occlusion_end");
    q2m_occlusion_begin(0);
    expect("left occlusion query open");
    q2m_occlusion_begin(Q2M_MAX_FLARE_QUERIES);
    q2m_occlusion_end(0);
    expect("occlusion_begin cmd=0 slot=1024");
    q2m_occlusion_begin(0);
    q2m_occlusion_end(Q2M_MAX_FLARE_QUERIES);
    expect("occlusion_end cmd=1 slot=1024");

    md5(64, 80, 248, NULL);
    md5(64, 176, 80, NULL);
    md5(32, 80, 248, "invalid bytes=32");
    md5(65, 80, 248, "invalid bytes=65");
    md5(64, 192, 80, "weight_ofs");
    md5(64, 80, 252, "jointnum_ofs");
    md5(64, 80, 251, "jointnum_ofs");
    q2m_cmd_shutdown();
    puts("q2m validator passed");
    return 0;
}
