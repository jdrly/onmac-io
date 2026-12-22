#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#import "../pipeline.h"

#define FIELD(type, name, kind, count) {#name, offsetof(type, name), MTLDataType##kind, count}

typedef struct {
    const char *name;
    size_t offset;
    MTLDataType type;
    NSUInteger count;
} field;

static void require(BOOL condition, NSString *message)
{
    if (!condition) {
        fprintf(stderr, "iwmtlshadercheck: %s\n", message.UTF8String);
        exit(1);
    }
}

static NSArray<id<MTLBinding>> *used(NSArray<id<MTLBinding>> *bindings)
{
    return [bindings filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(id<MTLBinding> binding, NSDictionary *names) {
        return binding.used;
    }]];
}

static id<MTLBinding> find(NSArray<id<MTLBinding>> *bindings, NSUInteger count, MTLBindingType type, NSUInteger index,
    NSString *function)
{
    id<MTLBinding> found = nil;
    bindings = used(bindings);
    for (id<MTLBinding> binding in bindings)
        if (binding.type == type && binding.index == index)
            found = binding;
    require(found && bindings.count == count, [NSString stringWithFormat:@"%@ bindings drifted: %@", function, bindings]);
    return found;
}

static void layout(id<MTLBinding> binding, const char *name, size_t size, const field *fields, size_t count)
{
    id<MTLBufferBinding> buffer = (id<MTLBufferBinding>)binding;
    MTLStructType *type = buffer.bufferStructType;
    require(buffer.bufferDataSize == size && type.members.count == count,
        [NSString stringWithFormat:@"%s size or members drifted", name]);
    for (size_t i = 0; i < count; ++i) {
        MTLStructMember *member = [type memberByName:@(fields[i].name)];
        MTLArrayType *array = fields[i].count ? member.arrayType : nil;
        require(member && member.offset == fields[i].offset &&
            (fields[i].count ? array.elementType == fields[i].type && array.arrayLength == fields[i].count :
                member.dataType == fields[i].type),
            [NSString stringWithFormat:@"%s.%s drifted", name, fields[i].name]);
    }
}

static void integers3d(id<MTLBinding> binding, MTLBindingAccess access, NSString *name)
{
    id<MTLTextureBinding> texture = (id<MTLTextureBinding>)binding;
    require(texture.textureType == MTLTextureType3D && texture.textureDataType == MTLDataTypeUInt &&
        texture.access == access, [name stringByAppendingString:@" table drifted"]);
}

static void image(id<MTLBinding> binding, MTLTextureType type, NSString *name)
{
    id<MTLTextureBinding> texture = (id<MTLTextureBinding>)binding;
    require(texture.textureType == type && texture.textureDataType == MTLDataTypeFloat,
        [name stringByAppendingString:@" drifted"]);
}

static void texture2d(id<MTLBinding> binding, NSString *name) { image(binding, MTLTextureType2D, name); }

static void words(id<MTLBinding> binding, size_t size, NSString *name)
{
    require(((id<MTLBufferBinding>)binding).bufferDataSize == size, [name stringByAppendingString:@" drifted"]);
}

static void lodbias(id<MTLBinding> binding)
{
    id<MTLBufferBinding> buffer = (id<MTLBufferBinding>)binding;
    require(buffer.bufferDataType == MTLDataTypeFloat && buffer.bufferDataSize == sizeof(float), @"lodbias drifted");
}

static id<MTLFunction> entry(id<MTLLibrary> library, NSString *name, NSUInteger stage)
{
    if (stage != MTLFunctionTypeFragment)
        return [library newFunctionWithName:name];
    MTLFunctionConstantValues *constants = [MTLFunctionConstantValues new];
    BOOL off = NO;
    unsigned dither = 0;
    [constants setConstantValue:&off type:MTLDataTypeBool atIndex:IW_ACCUMULATE];
    [constants setConstantValue:&dither type:MTLDataTypeUInt atIndex:IW_DITHER];
    [constants setConstantValue:&off type:MTLDataTypeBool atIndex:IW_AFFINE];
    return [library newFunctionWithName:name constantValues:constants error:NULL];
}

static void matrix(id<MTLBinding> binding)
{
    id<MTLBufferBinding> view = (id<MTLBufferBinding>)binding;
    require(view.bufferDataType == MTLDataTypeFloat4x4 && view.bufferDataSize == 16 * sizeof(float), @"view matrix drifted");
}

int main(int argc, char **argv)
{
    @autoreleasepool {
        require(argc == 2, @"usage: iwmtlshadercheck <metallib>");
        NSURL *url = [NSURL fileURLWithPath:@(argv[1])];
        NSData *data = [NSData dataWithContentsOfURL:url];
        require(data.length > 4 && !memcmp(data.bytes, "MTLB", 4), @"missing MTLB magic");
        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        NSError *error = nil;
        id<MTLLibrary> library = [device newLibraryWithURL:url error:&error];
        require(library != nil, [NSString stringWithFormat:@"no library: %@", error]);

        NSDictionary<NSString *, NSNumber *> *manifest = @{
#define ENTRY(name, stage) @#name: @(MTLFunctionType##stage),
            IW_SHADERS(ENTRY)
#undef ENTRY
        };
        NSSet *names = [NSSet setWithArray:library.functionNames];
        require([names isEqualToSet:[NSSet setWithArray:manifest.allKeys]],
            [NSString stringWithFormat:@"entry points drifted: %@", names]);
        for (NSString *name in manifest)
            require(entry(library, name, manifest[name].unsignedIntegerValue).functionType == manifest[name].unsignedIntegerValue,
                [name stringByAppendingString:@" has the wrong stage"]);

        MTLRenderPipelineReflection *layouts[IW_LAYOUTS][IW_PIPELINES];
        unsigned pipelines = 0;
        const struct {
            unsigned samples, look;
        } builds[] = {
            {4, 0}, {2, 0}, {1, 1 << IW_LOOK_WORLD | 1 << IW_LOOK_WATER | 1 << IW_LOOK_EFFECTS | 1 << IW_LOOK_MODELS},
            {1, 2 << IW_LOOK_WORLD | 2 << IW_LOOK_WATER | 1 << IW_LOOK_MODELS | 1 << IW_LOOK_AFFINE}, {1, 0},
        };
        for (size_t build = 0; build < sizeof(builds) / sizeof(*builds); ++build) {
            if (![device supportsTextureSampleCount:builds[build].samples])
                continue;
            for (iw_layout targets = 0; targets < IW_LAYOUTS; ++targets)
                for (iw_pipeline which = 0; which < IW_PIPELINES; ++which) {
                    MTLRenderPipelineReflection *reflection = nil;
                    if (IW_HasLayout(which, targets)) {
                        require(IW_Pipeline(library, which, targets, builds[build].samples, builds[build].look, &reflection) != nil, @"pipeline creation failed");
                        ++pipelines;
                    }
                    layouts[targets][which] = reflection;
                }
        }
        MTLRenderPipelineReflection * __strong *reflections = layouts[IW_PLAIN];
        const field vertex_fields[] = {
            FIELD(glvert_t, pos, Float, 3), FIELD(glvert_t, st, Float, 4), FIELD(glvert_t, lmofs, Float, 0),
            FIELD(glvert_t, styles, UInt, 0),
        };
        const field instance_fields[] = {
            FIELD(iw_instance, world, Float, 12), FIELD(iw_instance, bias, Float, 0), FIELD(iw_instance, padding, Float, 3),
        };
        const field model_fields[] = {
            FIELD(iw_model, world, Float, 12), FIELD(iw_model, light, Float, 3), FIELD(iw_model, alpha, Float, 0),
            FIELD(iw_model, shade, Float, 3), FIELD(iw_model, blend, Float, 0), FIELD(iw_model, poses, UInt, 2),
            FIELD(iw_model, limit, Float, 0), FIELD(iw_model, bind, UInt, 0),
        };
        const field bone4_fields[] = {
            FIELD(iw_bonevert4, points, Float, 16), FIELD(iw_bonevert4, st, Float, 2), FIELD(iw_bonevert4, normal, Char, 4),
            FIELD(iw_bonevert4, joints, UChar, 4),
        };
        const field bone8_fields[] = {
            FIELD(iw_bonevert8, points, Float, 32), FIELD(iw_bonevert8, st, Float, 2), FIELD(iw_bonevert8, normal, Char, 4),
            FIELD(iw_bonevert8, joints, UChar, 8),
        };
        const field call_fields[] = {
            FIELD(iw_call, command, UInt, 0), FIELD(iw_call, instance, UInt, 0), FIELD(iw_call, count, UInt, 0),
            FIELD(iw_call, glow, UInt, 0), FIELD(iw_call, alpha, Float, 0),
        };
        const field command_fields[] = {
            FIELD(bmodel_draw_indirect_t, count, UInt, 0), FIELD(bmodel_draw_indirect_t, instanceCount, UInt, 0),
            FIELD(bmodel_draw_indirect_t, firstIndex, UInt, 0), FIELD(bmodel_draw_indirect_t, baseVertex, UInt, 0),
            FIELD(bmodel_draw_indirect_t, baseInstance, UInt, 0),
        };
        const field surface_fields[] = {
            FIELD(bmodel_gpu_surf_t, plane, Float, 4), FIELD(bmodel_gpu_surf_t, framecount, UInt, 0),
            FIELD(bmodel_gpu_surf_t, texnum, UInt, 0), FIELD(bmodel_gpu_surf_t, numedges, UInt, 0),
            FIELD(bmodel_gpu_surf_t, firstvert, UInt, 0), FIELD(bmodel_gpu_surf_t, mins, Float, 3),
            FIELD(bmodel_gpu_surf_t, padding0, UInt, 0), FIELD(bmodel_gpu_surf_t, maxs, Float, 3),
            FIELD(bmodel_gpu_surf_t, padding1, UInt, 0),
        };
        const field mark_fields[] = {
            FIELD(bmodel_gpu_marksurf_t, packedleafsky, UInt, 0), FIELD(bmodel_gpu_marksurf_t, surfindex, UInt, 0),
        };
        const field cull_fields[] = {
            FIELD(iw_cull, planes, Float, 16), FIELD(iw_cull, origin, Float, 3), FIELD(iw_cull, oldskyleaf, UInt, 0),
            FIELD(iw_cull, framecount, UInt, 0), FIELD(iw_cull, padding, UInt, 3),
        };
        const field light_fields[] = {
            FIELD(gpulightbuffer_t, tiles, Float, 4), FIELD(gpulightbuffer_t, slopes, Float, 2),
            FIELD(gpulightbuffer_t, zlogscale, Float, 0), FIELD(gpulightbuffer_t, zlogbias, Float, 0),
            FIELD(gpulightbuffer_t, origin, Float, 3), FIELD(gpulightbuffer_t, numlights, UInt, 0),
            FIELD(gpulightbuffer_t, fogdata, Float, 4), FIELD(gpulightbuffer_t, skyfogdata, Float, 4),
            FIELD(gpulightbuffer_t, winddir, Float, 3), FIELD(gpulightbuffer_t, windphase, Float, 0),
            FIELD(gpulightbuffer_t, time, Float, 0), FIELD(gpulightbuffer_t, screendither, Float, 0),
            FIELD(gpulightbuffer_t, texturedither, Float, 0),
            FIELD(gpulightbuffer_t, lightstyles, Float, IW_STYLES), FIELD(gpulightbuffer_t, lights, Struct, IW_LIGHTS),
        };
        const field corner_fields[] = {FIELD(iw_corner, pos, Float, 3), FIELD(iw_corner, uv, Float, 2)};
        const field point_fields[] = {FIELD(iw_point, pos, Float, 3), FIELD(iw_point, color, UChar, 4)};
        const field lens_fields[] = {
            FIELD(iw_lens, warp, Float, 0), FIELD(iw_lens, aspect, Float, 0), FIELD(iw_lens, time, Float, 0),
            FIELD(iw_lens, smooth, Float, 0), FIELD(iw_lens, blend, Float, 4),
        };
        const field grade_fields[] = {
            FIELD(iw_grade, gamma, Float, 0), FIELD(iw_grade, contrast, Float, 0), FIELD(iw_grade, dither, Float, 0),
            FIELD(iw_grade, scale, Float, 0), FIELD(iw_grade, blend, Float, 4),
        };
        const NSUInteger buffers[IW_KERNELS] = {
            [IW_CLEAR_INDIRECT] = 1, [IW_CULL_MARK] = 6, [IW_GATHER_INDIRECT] = 3, [IW_GATHER_BATCH] = 4, [IW_CLUSTER_LIGHTS] = 3,
            [IW_PALETTE_INIT] = 3, [IW_PALETTE_POSTPROCESS] = 3,
        };
        for (iw_kernel which = 0; which < IW_KERNELS; ++which) {
            MTLComputePipelineReflection *reflection = nil;
            require(IW_Kernel(library, which, &reflection) != nil, @"kernel creation failed");
            NSArray<id<MTLBinding>> *kernel = reflection.bindings;
            NSUInteger count = buffers[which];
            if (which == IW_CLUSTER_LIGHTS) {
                integers3d(find(kernel, count, MTLBindingTypeTexture, IW_CULL_CLUSTERS, @"cluster_lights"),
                    MTLBindingAccessWriteOnly, @"cluster_lights");
                layout(find(kernel, count, MTLBindingTypeBuffer, IW_CULL_LIGHTS, @"cluster_lights"), "gpulightbuffer_t",
                    sizeof(gpulightbuffer_t), light_fields, 15);
                find(kernel, count, MTLBindingTypeBuffer, IW_CULL_PLACES, @"cluster_lights");
                continue;
            }
            if (which == IW_PALETTE_INIT) {
                words(find(kernel, count, MTLBindingTypeBuffer, IW_INIT_COLORS, @"palette_init"), sizeof(unsigned), @"palette_init");
                words(find(kernel, count, MTLBindingTypeBuffer, IW_INIT_METRIC, @"palette_init"), sizeof(unsigned), @"palette_init");
                integers3d(find(kernel, count, MTLBindingTypeTexture, IW_INIT_TABLE, @"palette_init"), MTLBindingAccessWriteOnly,
                    @"palette_init");
                continue;
            }
            if (which == IW_PALETTE_POSTPROCESS) {
                words(find(kernel, count, MTLBindingTypeBuffer, IW_REMAP_COLORS, @"palette_postprocess"), sizeof(unsigned), @"palette");
                words(find(kernel, count, MTLBindingTypeBuffer, IW_REMAPPED, @"palette_postprocess"), sizeof(unsigned), @"palette");
                layout(find(kernel, count, MTLBindingTypeBuffer, IW_REMAP_GRADE, @"palette_postprocess"), "iw_grade", sizeof(iw_grade),
                    grade_fields, 5);
                continue;
            }
            layout(find(kernel, count, MTLBindingTypeBuffer, IW_CULL_COMMANDS, @"kernel"), "bmodel_draw_indirect_t",
                sizeof(bmodel_draw_indirect_t), command_fields, 5);
            if (which == IW_CULL_MARK) {
                find(kernel, count, MTLBindingTypeBuffer, IW_CULL_INDICES, @"cull_mark");
                find(kernel, count, MTLBindingTypeBuffer, IW_CULL_VIS, @"cull_mark");
                layout(find(kernel, count, MTLBindingTypeBuffer, IW_CULL_SURFACES, @"cull_mark"), "bmodel_gpu_surf_t",
                    sizeof(bmodel_gpu_surf_t), surface_fields, 9);
                layout(find(kernel, count, MTLBindingTypeBuffer, IW_CULL_MARKS, @"cull_mark"), "bmodel_gpu_marksurf_t",
                    sizeof(bmodel_gpu_marksurf_t), mark_fields, 2);
                layout(find(kernel, count, MTLBindingTypeBuffer, IW_CULL_FRAME, @"cull_mark"), "iw_cull",
                    sizeof(iw_cull), cull_fields, 5);
            } else if (which != IW_CLEAR_INDIRECT) {
                layout(find(kernel, count, MTLBindingTypeBuffer, IW_CULL_CALLS, @"gather"), "iw_call", sizeof(iw_call),
                    call_fields, 5);
                find(kernel, count, MTLBindingTypeBuffer, IW_CULL_DRAWS, @"gather");
            }
            if (which == IW_GATHER_BATCH)
                find(kernel, count, MTLBindingTypeBuffer, IW_CULL_INDICES, @"gather_batch");
        }
        for (unsigned i = 0; i < IW_LAYOUTS * (IW_BATCH_WINDY_SKY + 1); ++i) {
            iw_pipeline which = (iw_pipeline)(i / IW_LAYOUTS);
            MTLRenderPipelineReflection *reflection = layouts[i % IW_LAYOUTS][which];
            if (which == IW_WORLD_SKY_MASK)
                require(!reflection.fragmentBindings.count, @"sky mask has fragment bindings");
            if (which == IW_WORLD_SKY_MASK || !reflection)
                continue;
            NSArray<id<MTLBinding>> *vertex = reflection.vertexBindings;
            layout(find(vertex, 5, MTLBindingTypeBuffer, IW_WORLD_VERTICES, @"world vertex"), "glvert_t",
                sizeof(glvert_t), vertex_fields, 4);
            layout(find(vertex, 5, MTLBindingTypeBuffer, IW_WORLD_INSTANCES, @"world vertex"), "iw_instance",
                sizeof(iw_instance), instance_fields, 3);
            layout(find(vertex, 5, MTLBindingTypeBuffer, IW_WORLD_CALLS, @"world vertex"), "iw_call", sizeof(iw_call),
                call_fields, 5);
            matrix(find(vertex, 5, MTLBindingTypeBuffer, IW_WORLD_VIEW, @"world vertex"));
            layout(find(vertex, 5, MTLBindingTypeBuffer, IW_WORLD_STYLES, @"world vertex"), "gpulightbuffer_t",
                sizeof(gpulightbuffer_t), light_fields, 15);
            BOOL batch = which >= IW_BATCH_SOLID;
            iw_pipeline pass = batch ? which - IW_BATCH_SOLID : which;
            BOOL layered = pass == IW_WORLD_LAYERED_SKY, cube = pass == IW_WORLD_CUBE_SKY || pass == IW_WORLD_WINDY_SKY;
            BOOL sky = layered || cube, water = pass == IW_WORLD_WATER || pass == IW_WORLD_WATER_BLEND;
            NSString *name = [NSString stringWithFormat:@"pipeline %d fragment", which];
            NSArray<id<MTLBinding>> *fragment = reflection.fragmentBindings;
            NSUInteger count = batch ? (sky ? 2 : water ? 3 : 4) : cube ? 3 : sky || water ? 4 : 7;
            layout(find(fragment, count, MTLBindingTypeBuffer, IW_WORLD_LIGHTS, name), "gpulightbuffer_t",
                sizeof(gpulightbuffer_t), light_fields, 15);
            if (!sky)
                lodbias(find(fragment, count, MTLBindingTypeBuffer, IW_LODBIAS, name));
            if (batch) {
                find(fragment, count, MTLBindingTypeBuffer, IW_WORLD_MATERIALS, name);
                if (sky || water)
                    continue;
                id<MTLBufferBinding> clusters = (id<MTLBufferBinding>)find(fragment, count, MTLBindingTypeBuffer,
                    IW_BATCH_CLUSTERS, name);
                require(clusters.bufferDataSize == sizeof(MTLResourceID), @"batch fragment clusters drifted");
                continue;
            }
            image(find(fragment, count, MTLBindingTypeTexture, IW_IMAGE_TEXTURE, name),
                cube ? MTLTextureTypeCube : MTLTextureType2D, name);
            find(fragment, count, MTLBindingTypeSampler, IW_IMAGE_SAMPLER, name);
            if (cube || water)
                continue;
            texture2d(find(fragment, count, MTLBindingTypeTexture, IW_WORLD_GLOW, name), name);
            if (layered)
                continue;
            texture2d(find(fragment, count, MTLBindingTypeTexture, IW_WORLD_LIGHTMAP, name), name);
            integers3d(find(fragment, count, MTLBindingTypeTexture, IW_WORLD_CLUSTERS, name), MTLBindingAccessReadOnly, name);
        }
        NSArray<id<MTLBinding>> *skybox = reflections[IW_SKYBOX].fragmentBindings;
        matrix(find(reflections[IW_SKYBOX].vertexBindings, 1, MTLBindingTypeBuffer, IW_WORLD_VIEW, @"skybox_vertex"));
        texture2d(find(skybox, 3, MTLBindingTypeTexture, IW_IMAGE_TEXTURE, @"skybox_fragment"), @"skybox texture");
        find(skybox, 3, MTLBindingTypeSampler, IW_IMAGE_SAMPLER, @"skybox_fragment");
        layout(find(skybox, 3, MTLBindingTypeBuffer, IW_WORLD_LIGHTS, @"skybox_fragment"), "gpulightbuffer_t",
            sizeof(gpulightbuffer_t), light_fields, 15);
        for (unsigned i = IW_LAYOUTS * IW_MDL_SOLID; i < IW_LAYOUTS * (IW_MD5_HEAVY_CUTOUT_BLEND + 1); ++i) {
            iw_pipeline which = (iw_pipeline)(i / IW_LAYOUTS);
            MTLRenderPipelineReflection *reflection = layouts[i % IW_LAYOUTS][which];
            if (!reflection)
                continue;
            NSString *name = [NSString stringWithFormat:@"model pipeline %d", which];
            NSArray<id<MTLBinding>> *vertex = reflection.vertexBindings, *fragment = reflection.fragmentBindings;
            id<MTLBinding> verts = find(vertex, 5, MTLBindingTypeBuffer, IW_MODEL_VERTS, name);
            words(find(vertex, 5, MTLBindingTypeBuffer, IW_MODEL_POSES, name),
                (which < IW_MD5_SOLID ? 2 : 4) * sizeof(float), name);
            if (which < IW_MD5_SOLID)
                words(verts, 2 * sizeof(float), name);
            else if (which < IW_MD5_HEAVY_SOLID)
                layout(verts, "iw_bonevert4", sizeof(iw_bonevert4), bone4_fields, 4);
            else
                layout(verts, "iw_bonevert8", sizeof(iw_bonevert8), bone8_fields, 4);
            layout(find(vertex, 5, MTLBindingTypeBuffer, IW_MODEL_INSTANCES, name), "iw_model", sizeof(iw_model), model_fields, 8);
            matrix(find(vertex, 5, MTLBindingTypeBuffer, IW_WORLD_VIEW, name));
            layout(find(vertex, 5, MTLBindingTypeBuffer, IW_WORLD_STYLES, name), "gpulightbuffer_t", sizeof(gpulightbuffer_t),
                light_fields, 15);
            texture2d(find(fragment, 6, MTLBindingTypeTexture, IW_IMAGE_TEXTURE, name), name);
            texture2d(find(fragment, 6, MTLBindingTypeTexture, IW_WORLD_GLOW, name), name);
            find(fragment, 6, MTLBindingTypeSampler, IW_IMAGE_SAMPLER, name);
            lodbias(find(fragment, 6, MTLBindingTypeBuffer, IW_LODBIAS, name));
            words(find(fragment, 6, MTLBindingTypeBuffer, IW_MODEL_GLOW, name), sizeof(unsigned), name);
            layout(find(fragment, 6, MTLBindingTypeBuffer, IW_WORLD_LIGHTS, name), "gpulightbuffer_t", sizeof(gpulightbuffer_t),
                light_fields, 15);
        }
        NSArray<id<MTLBinding>> *sprite = reflections[IW_SPRITE].vertexBindings, *cloth = reflections[IW_SPRITE].fragmentBindings;
        layout(find(sprite, 3, MTLBindingTypeBuffer, IW_EFFECT_POINTS, @"sprite_vertex"), "iw_corner", sizeof(iw_corner), corner_fields, 2);
        matrix(find(sprite, 3, MTLBindingTypeBuffer, IW_WORLD_VIEW, @"sprite_vertex"));
        layout(find(sprite, 3, MTLBindingTypeBuffer, IW_WORLD_STYLES, @"sprite_vertex"), "gpulightbuffer_t", sizeof(gpulightbuffer_t),
            light_fields, 15);
        texture2d(find(cloth, 4, MTLBindingTypeTexture, IW_IMAGE_TEXTURE, @"sprite_fragment"), @"sprite texture");
        find(cloth, 4, MTLBindingTypeSampler, IW_IMAGE_SAMPLER, @"sprite_fragment");
        lodbias(find(cloth, 4, MTLBindingTypeBuffer, IW_LODBIAS, @"sprite_fragment"));
        layout(find(cloth, 4, MTLBindingTypeBuffer, IW_WORLD_LIGHTS, @"sprite_fragment"), "gpulightbuffer_t", sizeof(gpulightbuffer_t),
            light_fields, 15);
        MTLRenderPipelineReflection *const dots[] = {
            layouts[IW_PLAIN][IW_PARTICLE_SQUARE], layouts[IW_DIRECT][IW_PARTICLE_SQUARE], layouts[IW_PLAIN][IW_PARTICLE_ROUND],
            layouts[IW_VEILED][IW_PARTICLE_ROUND],
        };
        for (size_t i = 0; i < sizeof(dots) / sizeof(*dots); ++i) {
            NSArray<id<MTLBinding>> *vertex = dots[i].vertexBindings;
            layout(find(vertex, 4, MTLBindingTypeBuffer, IW_EFFECT_POINTS, @"particle_vertex"), "iw_point", sizeof(iw_point), point_fields, 2);
            words(find(vertex, 4, MTLBindingTypeBuffer, IW_PARTICLE_SIZE, @"particle_vertex"), sizeof(float), @"particle size");
            matrix(find(vertex, 4, MTLBindingTypeBuffer, IW_WORLD_VIEW, @"particle_vertex"));
            layout(find(vertex, 4, MTLBindingTypeBuffer, IW_WORLD_STYLES, @"particle_vertex"), "gpulightbuffer_t",
                sizeof(gpulightbuffer_t), light_fields, 15);
            layout(find(dots[i].fragmentBindings, 1, MTLBindingTypeBuffer, IW_WORLD_LIGHTS, @"particle fragment"), "gpulightbuffer_t",
                sizeof(gpulightbuffer_t), light_fields, 15);
        }
        NSArray<id<MTLBinding>> *line = reflections[IW_LINES].vertexBindings;
        layout(find(line, 2, MTLBindingTypeBuffer, IW_EFFECT_POINTS, @"line_vertex"), "iw_point", sizeof(iw_point), point_fields, 2);
        matrix(find(line, 2, MTLBindingTypeBuffer, IW_WORLD_VIEW, @"line_vertex"));
        require(!reflections[IW_LINES].fragmentBindings.count, @"lines have fragment bindings");
        require(!layouts[IW_DIRECT][IW_RESOLVE].vertexBindings.count, @"resolve has vertex bindings");
        const field gui_fields[] = {
            FIELD(guivertex_t, pos, Float, 2), FIELD(guivertex_t, uv, Float, 2), FIELD(guivertex_t, color, UChar, 4),
        };
        for (iw_pipeline which = IW_GUI_ALPHA; which <= IW_GUI_MULTIPLY; ++which) {
            NSArray<id<MTLBinding>> *fragment = reflections[which].fragmentBindings;
            layout(find(reflections[which].vertexBindings, 2, MTLBindingTypeBuffer, IW_GUI_VERTICES, @"gui_vertex"),
                "guivertex_t", sizeof(guivertex_t), gui_fields, 3);
            words(find(reflections[which].vertexBindings, 2, MTLBindingTypeBuffer, IW_GUI_SIZE, @"gui_vertex"), 2 * sizeof(float), @"gui size");
            texture2d(find(fragment, 3, MTLBindingTypeTexture, IW_IMAGE_TEXTURE, @"gui_fragment"), @"gui texture");
            find(fragment, 3, MTLBindingTypeSampler, IW_IMAGE_SAMPLER, @"gui_fragment");
            lodbias(find(fragment, 3, MTLBindingTypeBuffer, IW_LODBIAS, @"gui_fragment"));
        }
        const iw_pipeline views[] = {IW_VIEW_BLEND, IW_VIEW_SCALE, IW_VIEW_WARP};
        for (size_t i = 0; i < sizeof(views) / sizeof(*views); ++i) {
            BOOL blend = views[i] == IW_VIEW_BLEND;
            MTLRenderPipelineReflection *reflection = layouts[blend ? IW_PLAIN : IW_FLAT][views[i]];
            NSArray<id<MTLBinding>> *fragment = reflection.fragmentBindings;
            layout(find(fragment, blend ? 1 : 2, MTLBindingTypeBuffer, IW_VIEW_LENS, @"view fragment"), "iw_lens", sizeof(iw_lens),
                lens_fields, 5);
            if (!blend)
                texture2d(find(fragment, 2, MTLBindingTypeTexture, IW_IMAGE_TEXTURE, @"view fragment"), @"view texture");
            require(!reflection.vertexBindings.count, @"unexpected bindings");
        }
        for (iw_pipeline which = IW_PRESENT; which <= IW_PRESENT_DITHERED; ++which) {
            NSArray<id<MTLBinding>> *fragment = layouts[IW_OUTPUT][which].fragmentBindings;
            BOOL palette = which >= IW_PRESENT_PALETTE, graded = which == IW_PRESENT_GRADED || which == IW_PRESENT_DITHERED;
            NSUInteger count = 1 + graded + palette * 2;
            texture2d(find(fragment, count, MTLBindingTypeTexture, IW_PRESENT_COLOR, @"present fragment"), @"present texture");
            if (graded)
                layout(find(fragment, count, MTLBindingTypeBuffer, IW_PRESENT_GRADE, @"present fragment"), "iw_grade", sizeof(iw_grade),
                    grade_fields, 5);
            if (palette) {
                integers3d(find(fragment, count, MTLBindingTypeTexture, IW_PRESENT_TABLE, @"present fragment"), MTLBindingAccessReadOnly,
                    @"palette");
                words(find(fragment, count, MTLBindingTypeBuffer, IW_PRESENT_COLORS, @"present fragment"), sizeof(unsigned), @"palette");
            }
            require(!layouts[IW_OUTPUT][which].vertexBindings.count, @"unexpected bindings");
        }
        printf("MTLB with %lu entry points, %u pipelines, %d kernels and matching bindings on %s\n",
            (unsigned long)manifest.count, pipelines, IW_KERNELS, device.name.UTF8String);
    }
    return 0;
}
