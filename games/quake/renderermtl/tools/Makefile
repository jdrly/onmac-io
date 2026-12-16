OUT_DIR ?= .
RMTL_SHADER_SRC_DIR := ../shaders
RMTL_SHADER_OBJ_DIR := $(OUT_DIR)/air
RMTL_METALLIB       ?= $(OUT_DIR)/renderermtl.metallib
METALLIB            ?= $(RMTL_METALLIB)

CC      ?= clang
CFLAGS  ?= -O2 -Wall -Wextra -Werror
OBJCFLAGS := -fobjc-arc -framework Foundation -framework Metal

TOOL := $(OUT_DIR)/mtlshadercheck

include ../shaders.mk

.PHONY: all metallib check clean

all: $(TOOL)

metallib: $(RMTL_METALLIB)

$(TOOL): mtlshadercheck.m ../mtl_shaders.c ../mtl_shaders.h
	@mkdir -p $(@D)
	$(CC) $(CFLAGS) $(OBJCFLAGS) -I.. mtlshadercheck.m ../mtl_shaders.c -o $@

check: $(TOOL) $(METALLIB)
	$(TOOL) $(METALLIB)

clean:
	rm -rf $(TOOL) $(RMTL_SHADER_OBJ_DIR) $(OUT_DIR)/renderermtl.metallib
