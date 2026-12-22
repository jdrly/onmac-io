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
        MTLRenderPipelineReflection *scene = reflections[IW_SCENE], *present = reflections[IW_PRESENT];
        const field scene_fields[] = {
            FIELD(iw_scene_vertex, position, Float4, 0), FIELD(iw_scene_vertex, color, Float4, 0),
        };
        layout(find(scene.vertexBindings, 1, MTLBindingTypeBuffer, IW_SCENE_VERTICES, @"scene_vertex"),
            "iw_scene_vertex", sizeof(iw_scene_vertex), scene_fields, 2);
        const field gui_fields[] = {
            FIELD(guivertex_t, pos, Float, 2), FIELD(guivertex_t, uv, Float, 2), FIELD(guivertex_t, color, UChar, 4),
        };
        for (iw_pipeline which = IW_GUI_ALPHA; which <= IW_GUI_MULTIPLY; ++which) {
            NSArray<id<MTLBinding>> *fragment = reflections[which].fragmentBindings;
            layout(find(reflections[which].vertexBindings, 1, MTLBindingTypeBuffer, IW_GUI_VERTICES, @"gui_vertex"),
                "guivertex_t", sizeof(guivertex_t), gui_fields, 3);
            id<MTLTextureBinding> image = (id<MTLTextureBinding>)find(fragment, 3, MTLBindingTypeTexture, IW_GUI_TEXTURE,
                @"gui_fragment");
            require(image.textureType == MTLTextureType2D && image.textureDataType == MTLDataTypeFloat,
                @"gui_fragment texture drifted");
            find(fragment, 3, MTLBindingTypeSampler, IW_GUI_SAMPLER, @"gui_fragment");
            id<MTLBufferBinding> bias = (id<MTLBufferBinding>)find(fragment, 3, MTLBindingTypeBuffer, IW_GUI_LODBIAS,
                @"gui_fragment");
            require(bias.bufferDataType == MTLDataTypeFloat && bias.bufferDataSize == sizeof(float),
                @"gui_fragment bias drifted");
        }
        id<MTLTextureBinding> color = (id<MTLTextureBinding>)find(present.fragmentBindings, 1, MTLBindingTypeTexture,
            IW_PRESENT_COLOR, @"present_fragment");
        require(color.textureType == MTLTextureType2D && color.textureDataType == MTLDataTypeFloat,
            @"present_fragment texture drifted");
        require(!scene.fragmentBindings.count && !present.vertexBindings.count, @"unexpected bindings");
        printf("MTLB with %lu entry points, %d pipelines and matching bindings on %s\n",
            (unsigned long)manifest.count, IW_PIPELINES, device.name.UTF8String);
    }
    return 0;
}
