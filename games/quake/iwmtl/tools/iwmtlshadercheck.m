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

static void clusters3d(id<MTLBinding> binding, MTLBindingAccess access, NSString *name)
{
    id<MTLTextureBinding> texture = (id<MTLTextureBinding>)binding;
    require(texture.textureType == MTLTextureType3D && texture.textureDataType == MTLDataTypeUInt &&
        texture.access == access, [name stringByAppendingString:@" clusters drifted"]);
}

static void texture2d(id<MTLBinding> binding, NSString *name)
{
    id<MTLTextureBinding> texture = (id<MTLTextureBinding>)binding;
    require(texture.textureType == MTLTextureType2D && texture.textureDataType == MTLDataTypeFloat,
        [name stringByAppendingString:@" drifted"]);
}

static void lodbias(id<MTLBinding> binding)
{
    id<MTLBufferBinding> buffer = (id<MTLBufferBinding>)binding;
    require(buffer.bufferDataType == MTLDataTypeFloat && buffer.bufferDataSize == sizeof(float), @"lodbias drifted");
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
            require([library newFunctionWithName:name].functionType == manifest[name].unsignedIntegerValue,
                [name stringByAppendingString:@" has the wrong stage"]);

        MTLRenderPipelineReflection *reflections[IW_PIPELINES];
        for (iw_pipeline which = 0; which < IW_PIPELINES; ++which) {
            MTLRenderPipelineReflection *reflection = nil;
            require(IW_Pipeline(library, which, &reflection) != nil, @"pipeline creation failed");
            reflections[which] = reflection;
        }
        MTLRenderPipelineReflection *present = reflections[IW_PRESENT];
        const field vertex_fields[] = {
            FIELD(glvert_t, pos, Float, 3), FIELD(glvert_t, st, Float, 4), FIELD(glvert_t, lmofs, Float, 0),
            FIELD(glvert_t, styles, UInt, 0),
        };
        const field instance_fields[] = {
            FIELD(iw_instance, world, Float, 12), FIELD(iw_instance, bias, Float, 0), FIELD(iw_instance, padding, Float, 3),
        };
        const field call_fields[] = {
            FIELD(iw_call, command, UInt, 0), FIELD(iw_call, instance, UInt, 0), FIELD(iw_call, count, UInt, 0),
            FIELD(iw_call, glow, UInt, 0),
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
            FIELD(gpulightbuffer_t, lightstyles, Float, IW_STYLES), FIELD(gpulightbuffer_t, lights, Struct, IW_LIGHTS),
        };
        const NSUInteger buffers[IW_KERNELS] = {
            [IW_CLEAR_INDIRECT] = 1, [IW_CULL_MARK] = 6, [IW_GATHER_INDIRECT] = 3, [IW_GATHER_BATCH] = 4, [IW_CLUSTER_LIGHTS] = 3,
        };
        for (iw_kernel which = 0; which < IW_KERNELS; ++which) {
            MTLComputePipelineReflection *reflection = nil;
            require(IW_Kernel(library, which, &reflection) != nil, @"kernel creation failed");
            NSArray<id<MTLBinding>> *kernel = reflection.bindings;
            NSUInteger count = buffers[which];
            if (which == IW_CLUSTER_LIGHTS) {
                clusters3d(find(kernel, count, MTLBindingTypeTexture, IW_CULL_CLUSTERS, @"cluster_lights"),
                    MTLBindingAccessWriteOnly, @"cluster_lights");
                layout(find(kernel, count, MTLBindingTypeBuffer, IW_CULL_LIGHTS, @"cluster_lights"), "gpulightbuffer_t",
                    sizeof(gpulightbuffer_t), light_fields, 8);
                find(kernel, count, MTLBindingTypeBuffer, IW_CULL_PLACES, @"cluster_lights");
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
                    call_fields, 4);
                find(kernel, count, MTLBindingTypeBuffer, IW_CULL_DRAWS, @"gather");
            }
            if (which == IW_GATHER_BATCH)
                find(kernel, count, MTLBindingTypeBuffer, IW_CULL_INDICES, @"gather_batch");
        }
        for (iw_pipeline which = IW_WORLD_SOLID; which <= IW_BATCH_CUTOUT; ++which) {
            NSArray<id<MTLBinding>> *vertex = reflections[which].vertexBindings;
            layout(find(vertex, 5, MTLBindingTypeBuffer, IW_WORLD_VERTICES, @"world_vertex"), "glvert_t",
                sizeof(glvert_t), vertex_fields, 4);
            layout(find(vertex, 5, MTLBindingTypeBuffer, IW_WORLD_INSTANCES, @"world_vertex"), "iw_instance",
                sizeof(iw_instance), instance_fields, 3);
            layout(find(vertex, 5, MTLBindingTypeBuffer, IW_WORLD_CALLS, @"world_vertex"), "iw_call", sizeof(iw_call),
                call_fields, 4);
            id<MTLBufferBinding> view = (id<MTLBufferBinding>)find(vertex, 5, MTLBindingTypeBuffer, IW_WORLD_VIEW,
                @"world_vertex");
            require(view.bufferDataType == MTLDataTypeFloat4x4 && view.bufferDataSize == 16 * sizeof(float),
                @"world_vertex view drifted");
            layout(find(vertex, 5, MTLBindingTypeBuffer, IW_WORLD_STYLES, @"world_vertex"), "gpulightbuffer_t",
                sizeof(gpulightbuffer_t), light_fields, 8);
            NSArray<id<MTLBinding>> *fragment = reflections[which].fragmentBindings;
            NSUInteger count = which >= IW_BATCH_SOLID ? 4 : 7;
            layout(find(fragment, count, MTLBindingTypeBuffer, IW_WORLD_LIGHTS, @"world fragment"), "gpulightbuffer_t",
                sizeof(gpulightbuffer_t), light_fields, 8);
            if (which >= IW_BATCH_SOLID) {
                id<MTLBufferBinding> clusters = (id<MTLBufferBinding>)find(fragment, count, MTLBindingTypeBuffer,
                    IW_BATCH_CLUSTERS, @"batch fragment");
                require(clusters.bufferDataSize == sizeof(MTLResourceID), @"batch fragment clusters drifted");
                find(fragment, count, MTLBindingTypeBuffer, IW_WORLD_MATERIALS, @"batch fragment");
                lodbias(find(fragment, count, MTLBindingTypeBuffer, IW_LODBIAS, @"batch fragment"));
                continue;
            }
            texture2d(find(fragment, count, MTLBindingTypeTexture, IW_IMAGE_TEXTURE, @"world fragment"), @"world texture");
            texture2d(find(fragment, count, MTLBindingTypeTexture, IW_WORLD_LIGHTMAP, @"world fragment"), @"world lightmap");
            texture2d(find(fragment, count, MTLBindingTypeTexture, IW_WORLD_GLOW, @"world fragment"), @"world glow");
            clusters3d(find(fragment, count, MTLBindingTypeTexture, IW_WORLD_CLUSTERS, @"world fragment"),
                MTLBindingAccessReadOnly, @"world fragment");
            find(fragment, count, MTLBindingTypeSampler, IW_IMAGE_SAMPLER, @"world fragment");
            lodbias(find(fragment, count, MTLBindingTypeBuffer, IW_LODBIAS, @"world fragment"));
        }
        const field gui_fields[] = {
            FIELD(guivertex_t, pos, Float, 2), FIELD(guivertex_t, uv, Float, 2), FIELD(guivertex_t, color, UChar, 4),
        };
        for (iw_pipeline which = IW_GUI_ALPHA; which <= IW_GUI_MULTIPLY; ++which) {
            NSArray<id<MTLBinding>> *fragment = reflections[which].fragmentBindings;
            layout(find(reflections[which].vertexBindings, 1, MTLBindingTypeBuffer, IW_GUI_VERTICES, @"gui_vertex"),
                "guivertex_t", sizeof(guivertex_t), gui_fields, 3);
            texture2d(find(fragment, 3, MTLBindingTypeTexture, IW_IMAGE_TEXTURE, @"gui_fragment"), @"gui texture");
            find(fragment, 3, MTLBindingTypeSampler, IW_IMAGE_SAMPLER, @"gui_fragment");
            lodbias(find(fragment, 3, MTLBindingTypeBuffer, IW_LODBIAS, @"gui_fragment"));
        }
        texture2d(find(present.fragmentBindings, 1, MTLBindingTypeTexture, IW_PRESENT_COLOR, @"present_fragment"),
            @"present texture");
        require(!present.vertexBindings.count, @"unexpected bindings");
        printf("MTLB with %lu entry points, %d pipelines, %d kernels and matching bindings on %s\n",
            (unsigned long)manifest.count, IW_PIPELINES, IW_KERNELS, device.name.UTF8String);
    }
    return 0;
}
