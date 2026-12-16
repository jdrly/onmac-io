XCRUN_METAL    ?= xcrun -sdk macosx metal
XCRUN_METALLIB ?= xcrun -sdk macosx metallib
MTL_STD        ?= -std=metal3.1
MTL_FLAGS      ?= -O2 -Werror $(MTL_STD) -I$(RMTL_SHADER_SRC_DIR)

ifndef echo_cmd
  echo_cmd = @echo
endif
ifndef Q
  Q = @
endif

RMTL_SHADER_HDRS := $(RMTL_SHADER_SRC_DIR)/mtl_common.h
RMTL_SHADER_AIRS :=

define RMTL_ADD_SHADER
RMTL_SHADER_AIRS += $$(RMTL_SHADER_OBJ_DIR)/$(1).air
$$(RMTL_SHADER_OBJ_DIR)/$(1).air: $$(RMTL_SHADER_SRC_DIR)/$(2) $$(RMTL_SHADER_HDRS)
	@mkdir -p $$(@D)
	$$(echo_cmd) "METAL $(1)"
	$$(Q)$$(XCRUN_METAL) $$(MTL_FLAGS) -DMTL_ENTRY=$(1) -DMTL_SHADER_$(1) $(3) -c $$< -o $$@
endef

$(eval $(call RMTL_ADD_SHADER,color_vert_spv,util.metal,))
$(eval $(call RMTL_ADD_SHADER,dot_vert_spv,util.metal,))
$(eval $(call RMTL_ADD_SHADER,fog_vert_spv,util.metal,))
$(eval $(call RMTL_ADD_SHADER,gamma_vert_spv,qlpost.metal,))

$(eval $(call RMTL_ADD_SHADER,blend_frag_spv,qlpost.metal,))
$(eval $(call RMTL_ADD_SHADER,bloom_frag_spv,qlpost.metal,))
$(eval $(call RMTL_ADD_SHADER,blur_frag_spv,qlpost.metal,))
$(eval $(call RMTL_ADD_SHADER,color_frag_spv,util.metal,))
$(eval $(call RMTL_ADD_SHADER,dot_frag_spv,util.metal,))
$(eval $(call RMTL_ADD_SHADER,fog_frag_spv,util.metal,))
$(eval $(call RMTL_ADD_SHADER,gamma_frag_spv,qlpost.metal,))
$(eval $(call RMTL_ADD_SHADER,gamma_inplace_frag_spv,qlpost.metal,))

$(eval $(call RMTL_ADD_SHADER,vert_light,light_vert.metal,))
$(eval $(call RMTL_ADD_SHADER,vert_light_fog,light_vert.metal,-DUSE_FOG))
$(eval $(call RMTL_ADD_SHADER,frag_light,light_frag.metal,))
$(eval $(call RMTL_ADD_SHADER,frag_light_fog,light_frag.metal,-DUSE_FOG))
$(eval $(call RMTL_ADD_SHADER,frag_light_line,light_frag.metal,-DUSE_LINE))
$(eval $(call RMTL_ADD_SHADER,frag_light_line_fog,light_frag.metal,-DUSE_LINE -DUSE_FOG))

$(eval $(call RMTL_ADD_SHADER,vert_tx0,gen_vert.metal,))
$(eval $(call RMTL_ADD_SHADER,vert_tx0_fog,gen_vert.metal,-DUSE_FOG))
$(eval $(call RMTL_ADD_SHADER,vert_tx0_env,gen_vert.metal,-DUSE_ENV))
$(eval $(call RMTL_ADD_SHADER,vert_tx0_env_fog,gen_vert.metal,-DUSE_FOG -DUSE_ENV))
$(eval $(call RMTL_ADD_SHADER,vert_tx0_ident1,gen_vert.metal,-DUSE_CLX_IDENT))
$(eval $(call RMTL_ADD_SHADER,vert_tx0_ident1_fog,gen_vert.metal,-DUSE_CLX_IDENT -DUSE_FOG))
$(eval $(call RMTL_ADD_SHADER,vert_tx0_ident1_env,gen_vert.metal,-DUSE_CLX_IDENT -DUSE_ENV))
$(eval $(call RMTL_ADD_SHADER,vert_tx0_ident1_env_fog,gen_vert.metal,-DUSE_CLX_IDENT -DUSE_FOG -DUSE_ENV))
$(eval $(call RMTL_ADD_SHADER,vert_tx0_fixed,gen_vert.metal,-DUSE_FIXED_COLOR))
$(eval $(call RMTL_ADD_SHADER,vert_tx0_fixed_fog,gen_vert.metal,-DUSE_FIXED_COLOR -DUSE_FOG))
$(eval $(call RMTL_ADD_SHADER,vert_tx0_fixed_env,gen_vert.metal,-DUSE_FIXED_COLOR -DUSE_ENV))
$(eval $(call RMTL_ADD_SHADER,vert_tx0_fixed_env_fog,gen_vert.metal,-DUSE_FIXED_COLOR -DUSE_FOG -DUSE_ENV))

$(eval $(call RMTL_ADD_SHADER,vert_tx1,gen_vert.metal,-DUSE_TX1))
$(eval $(call RMTL_ADD_SHADER,vert_tx1_fog,gen_vert.metal,-DUSE_TX1 -DUSE_FOG))
$(eval $(call RMTL_ADD_SHADER,vert_tx1_env,gen_vert.metal,-DUSE_TX1 -DUSE_ENV))
$(eval $(call RMTL_ADD_SHADER,vert_tx1_env_fog,gen_vert.metal,-DUSE_TX1 -DUSE_FOG -DUSE_ENV))
$(eval $(call RMTL_ADD_SHADER,vert_tx1_ident1,gen_vert.metal,-DUSE_CLX_IDENT -DUSE_TX1))
$(eval $(call RMTL_ADD_SHADER,vert_tx1_ident1_fog,gen_vert.metal,-DUSE_CLX_IDENT -DUSE_TX1 -DUSE_FOG))
$(eval $(call RMTL_ADD_SHADER,vert_tx1_ident1_env,gen_vert.metal,-DUSE_CLX_IDENT -DUSE_TX1 -DUSE_ENV))
$(eval $(call RMTL_ADD_SHADER,vert_tx1_ident1_env_fog,gen_vert.metal,-DUSE_CLX_IDENT -DUSE_TX1 -DUSE_FOG -DUSE_ENV))
$(eval $(call RMTL_ADD_SHADER,vert_tx1_fixed,gen_vert.metal,-DUSE_FIXED_COLOR -DUSE_TX1))
$(eval $(call RMTL_ADD_SHADER,vert_tx1_fixed_fog,gen_vert.metal,-DUSE_FIXED_COLOR -DUSE_TX1 -DUSE_FOG))
$(eval $(call RMTL_ADD_SHADER,vert_tx1_fixed_env,gen_vert.metal,-DUSE_FIXED_COLOR -DUSE_TX1 -DUSE_ENV))
$(eval $(call RMTL_ADD_SHADER,vert_tx1_fixed_env_fog,gen_vert.metal,-DUSE_FIXED_COLOR -DUSE_TX1 -DUSE_FOG -DUSE_ENV))
$(eval $(call RMTL_ADD_SHADER,vert_tx1_cl,gen_vert.metal,-DUSE_CL1 -DUSE_TX1))
$(eval $(call RMTL_ADD_SHADER,vert_tx1_cl_fog,gen_vert.metal,-DUSE_CL1 -DUSE_TX1 -DUSE_FOG))
$(eval $(call RMTL_ADD_SHADER,vert_tx1_cl_env,gen_vert.metal,-DUSE_CL1 -DUSE_TX1 -DUSE_ENV))
$(eval $(call RMTL_ADD_SHADER,vert_tx1_cl_env_fog,gen_vert.metal,-DUSE_CL1 -DUSE_TX1 -DUSE_ENV -DUSE_FOG))

$(eval $(call RMTL_ADD_SHADER,vert_tx2,gen_vert.metal,-DUSE_TX2))
$(eval $(call RMTL_ADD_SHADER,vert_tx2_fog,gen_vert.metal,-DUSE_TX2 -DUSE_FOG))
$(eval $(call RMTL_ADD_SHADER,vert_tx2_env,gen_vert.metal,-DUSE_TX2 -DUSE_ENV))
$(eval $(call RMTL_ADD_SHADER,vert_tx2_env_fog,gen_vert.metal,-DUSE_TX2 -DUSE_ENV -DUSE_FOG))
$(eval $(call RMTL_ADD_SHADER,vert_tx2_cl,gen_vert.metal,-DUSE_CL2 -DUSE_TX2))
$(eval $(call RMTL_ADD_SHADER,vert_tx2_cl_fog,gen_vert.metal,-DUSE_CL2 -DUSE_TX2 -DUSE_FOG))
$(eval $(call RMTL_ADD_SHADER,vert_tx2_cl_env,gen_vert.metal,-DUSE_CL2 -DUSE_TX2 -DUSE_ENV))
$(eval $(call RMTL_ADD_SHADER,vert_tx2_cl_env_fog,gen_vert.metal,-DUSE_CL2 -DUSE_TX2 -DUSE_ENV -DUSE_FOG))

$(eval $(call RMTL_ADD_SHADER,frag_tx0,gen_frag.metal,-DUSE_ATEST))
$(eval $(call RMTL_ADD_SHADER,frag_tx0_fog,gen_frag.metal,-DUSE_ATEST -DUSE_FOG))
$(eval $(call RMTL_ADD_SHADER,frag_tx0_ident1,gen_frag.metal,-DUSE_CLX_IDENT -DUSE_ATEST))
$(eval $(call RMTL_ADD_SHADER,frag_tx0_ident1_fog,gen_frag.metal,-DUSE_CLX_IDENT -DUSE_ATEST -DUSE_FOG))
$(eval $(call RMTL_ADD_SHADER,frag_tx0_fixed,gen_frag.metal,-DUSE_FIXED_COLOR -DUSE_ATEST))
$(eval $(call RMTL_ADD_SHADER,frag_tx0_fixed_fog,gen_frag.metal,-DUSE_FIXED_COLOR -DUSE_ATEST -DUSE_FOG))
$(eval $(call RMTL_ADD_SHADER,frag_tx0_ent,gen_frag.metal,-DUSE_ENT_COLOR -DUSE_ATEST))
$(eval $(call RMTL_ADD_SHADER,frag_tx0_ent_fog,gen_frag.metal,-DUSE_ENT_COLOR -DUSE_ATEST -DUSE_FOG))
$(eval $(call RMTL_ADD_SHADER,frag_tx0_df,gen_frag.metal,-DUSE_CLX_IDENT -DUSE_ATEST -DUSE_DF))

$(eval $(call RMTL_ADD_SHADER,frag_tx1,gen_frag.metal,-DUSE_TX1))
$(eval $(call RMTL_ADD_SHADER,frag_tx1_fog,gen_frag.metal,-DUSE_TX1 -DUSE_FOG))
$(eval $(call RMTL_ADD_SHADER,frag_tx1_ident1,gen_frag.metal,-DUSE_CLX_IDENT -DUSE_TX1))
$(eval $(call RMTL_ADD_SHADER,frag_tx1_ident1_fog,gen_frag.metal,-DUSE_CLX_IDENT -DUSE_TX1 -DUSE_FOG))
$(eval $(call RMTL_ADD_SHADER,frag_tx1_fixed,gen_frag.metal,-DUSE_FIXED_COLOR -DUSE_TX1))
$(eval $(call RMTL_ADD_SHADER,frag_tx1_fixed_fog,gen_frag.metal,-DUSE_FIXED_COLOR -DUSE_TX1 -DUSE_FOG))
$(eval $(call RMTL_ADD_SHADER,frag_tx1_cl,gen_frag.metal,-DUSE_CL1 -DUSE_TX1))
$(eval $(call RMTL_ADD_SHADER,frag_tx1_cl_fog,gen_frag.metal,-DUSE_CL1 -DUSE_TX1 -DUSE_FOG))

$(eval $(call RMTL_ADD_SHADER,frag_tx2,gen_frag.metal,-DUSE_TX2))
$(eval $(call RMTL_ADD_SHADER,frag_tx2_fog,gen_frag.metal,-DUSE_TX2 -DUSE_FOG))
$(eval $(call RMTL_ADD_SHADER,frag_tx2_cl,gen_frag.metal,-DUSE_CL2 -DUSE_TX2))
$(eval $(call RMTL_ADD_SHADER,frag_tx2_cl_fog,gen_frag.metal,-DUSE_CL2 -DUSE_TX2 -DUSE_FOG))

$(eval $(call RMTL_ADD_SHADER,qlbright_frag_spv,qlpost.metal,))
$(eval $(call RMTL_ADD_SHADER,qlbloomgamma_frag_spv,qlpost.metal,))
$(eval $(call RMTL_ADD_SHADER,qlblur_frag_spv,qlpost.metal,))
$(eval $(call RMTL_ADD_SHADER,qlbloom_frag_spv,qlpost.metal,))
$(eval $(call RMTL_ADD_SHADER,qlcombine_frag_spv,qlpost.metal,))
$(eval $(call RMTL_ADD_SHADER,qlcopy_frag_spv,qlpost.metal,))

$(RMTL_METALLIB): $(RMTL_SHADER_AIRS)
	@mkdir -p $(@D)
	$(echo_cmd) "METALLIB $@"
	$(Q)$(XCRUN_METALLIB) $(RMTL_SHADER_AIRS) -o $@
