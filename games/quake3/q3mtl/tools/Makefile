OUT_DIR ?= .
Q3MTL_SHADER_SRC_DIR := ../shaders
Q3MTL_SHADER_OBJ_DIR := $(OUT_DIR)/air
Q3MTL_METALLIB       ?= $(OUT_DIR)/q3mtl.metallib
METALLIB             ?= $(Q3MTL_METALLIB)

CC      ?= clang
CFLAGS  ?= -O2 -Wall -Wextra -Werror
OBJCFLAGS := -fobjc-arc -framework Foundation -framework Metal

TOOL := $(OUT_DIR)/mtlshadercheck

.DEFAULT_GOAL := all
.PHONY: all metallib check clean

all: $(TOOL)

include ../shaders.mk

metallib: $(Q3MTL_METALLIB)

$(TOOL): mtlshadercheck.m ../mtl_shaders.c ../mtl_shaders.h
	@mkdir -p $(@D)
	$(CC) $(CFLAGS) $(OBJCFLAGS) -I.. mtlshadercheck.m ../mtl_shaders.c -o $@

check: $(TOOL) $(METALLIB)
	$(TOOL) $(METALLIB)

clean:
	rm -rf $(TOOL) $(Q3MTL_SHADER_OBJ_DIR) $(OUT_DIR)/q3mtl.metallib
