#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#import "../pipeline.h"

#define FIELD(type, name) {#name, offsetof(type, name)}

static void require(BOOL condition, NSString *message)
{
    if (!condition) {
        fprintf(stderr, "iwmtlshadercheck: %s\n", message.UTF8String);
        exit(1);
    }
}

static id<MTLBinding> only(NSArray<id<MTLBinding>> *bindings, MTLBindingType type, NSUInteger index, NSString *function)
{
    NSPredicate *used = [NSPredicate predicateWithBlock:^BOOL(id<MTLBinding> binding, NSDictionary *names) {
        return binding.used;
    }];
    bindings = [bindings filteredArrayUsingPredicate:used];
    require(bindings.count == 1 && bindings[0].type == type && bindings[0].index == index,
        [NSString stringWithFormat:@"%@ bindings drifted: %@", function, bindings]);
    return bindings[0];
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

        MTLRenderPipelineReflection *scene = nil, *present = nil;
        require(IW_Pipeline(library, IW_SCENE, &scene) && IW_Pipeline(library, IW_PRESENT, &present),
            @"pipeline creation failed");
        id<MTLBufferBinding> vertices = (id<MTLBufferBinding>)only(scene.vertexBindings, MTLBindingTypeBuffer,
            IW_SCENE_VERTICES, @"scene_vertex");
        require(vertices.bufferDataSize == sizeof(iw_scene_vertex), @"iw_scene_vertex size drifted");
        const struct { const char *name; size_t offset; } fields[] = {
            FIELD(iw_scene_vertex, position), FIELD(iw_scene_vertex, color),
        };
        MTLStructType *layout = vertices.bufferStructType;
        require(layout.members.count == sizeof(fields) / sizeof(*fields), @"iw_scene_vertex members drifted");
        for (size_t i = 0; i < layout.members.count; ++i) {
            MTLStructMember *member = [layout memberByName:@(fields[i].name)];
            require(member && member.offset == fields[i].offset && member.dataType == MTLDataTypeFloat4,
                [NSString stringWithFormat:@"iw_scene_vertex.%s drifted", fields[i].name]);
        }
        id<MTLTextureBinding> color = (id<MTLTextureBinding>)only(present.fragmentBindings, MTLBindingTypeTexture,
            IW_PRESENT_COLOR, @"present_fragment");
        require(color.textureType == MTLTextureType2D && color.textureDataType == MTLDataTypeFloat,
            @"present_fragment texture drifted");
        require(![scene.fragmentBindings count] && ![present.vertexBindings count], @"unexpected bindings");
        printf("MTLB with %lu entry points, %d pipelines and matching bindings on %s\n",
            (unsigned long)manifest.count, IW_PIPELINES, device.name.UTF8String);
    }
    return 0;
}
