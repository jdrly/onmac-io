/*
 * SPDX-License-Identifier: GPL-2.0-or-later
 * Copyright (C) 2026 QL on Mac contributors
 */

#define GAME_INIT 0
#define GAME_SHUTDOWN 1
#define GAME_RUN_FRAME 8
#define GAME_CONSOLE_COMMAND 9

#define VMTEST_DEFAULT_LOOPS 20000
#define VMTEST_MEM_WORDS 64

extern void trap_Print(const char *text);
extern int trap_Milliseconds(void);
extern int trap_Cvar_VariableIntegerValue(const char *var_name);
extern void trap_Cvar_VariableStringBuffer(const char *var_name, char *buffer, int bufsize);
extern int trap_GetEntityToken(char *buffer, int bufferSize);
extern int trap_PointContents(const float *point, int passEntityNum);

extern void *memset(void *dest, int c, unsigned int count);
extern void *memcpy(void *dest, const void *src, unsigned int count);
extern double sin(double x);
extern double cos(double x);
extern double sqrt(double x);
extern double floor(double x);
extern double ceil(double x);

static int vmtest_run_init(void);
static unsigned int fnv_mix(unsigned int h, unsigned int v);
static unsigned int test_integer_ops(unsigned int h);
static unsigned int test_float_ops(unsigned int h);
static unsigned int test_memory_ops(unsigned int h);
static int recurse_mix(int depth, int acc);
static unsigned int test_jump_table(unsigned int h, int iterations);
static unsigned int test_traps(unsigned int h, int *token_count_out, int *bsp_ok_out);
static char *append_str(char *dst, const char *src);
static char *append_hex32(char *dst, unsigned int v);
static char *append_int(char *dst, int v);

int vmMain(int command, int arg0, int arg1, int arg2, int arg3, int arg4, int arg5, int arg6, int arg7, int arg8, int arg9, int arg10, int arg11) {
	(void)arg0;
	(void)arg1;
	(void)arg2;
	(void)arg3;
	(void)arg4;
	(void)arg5;
	(void)arg6;
	(void)arg7;
	(void)arg8;
	(void)arg9;
	(void)arg10;
	(void)arg11;

	switch (command) {
	case GAME_INIT:
		return vmtest_run_init();
	case GAME_SHUTDOWN:
		trap_Print("Q3M_VMTEST_SHUTDOWN\n");
		return 0;
	case GAME_RUN_FRAME:
		return 0;
	case GAME_CONSOLE_COMMAND:
		return 0;
	default:
		return 0;
	}
}

static unsigned int fnv_mix(unsigned int h, unsigned int v) {
	h ^= v;
	h *= 16777619u;
	h ^= (h >> 13);
	return h;
}

static unsigned int test_integer_ops(unsigned int h) {
	int i;
	int s;
	unsigned int u;

	s = -1234567;
	u = 0x9e3779b9u;
	for (i = 1; i <= 64; i++) {
		int q;
		int r;
		s = (s * 17) - (i * 31) + (s >> 3);
		q = s / (i + 3);
		r = s % (i + 3);
		u = (u << 5) ^ (u >> 7) ^ (unsigned int)(q * 13 + r);
		if (q < 0) {
			u ^= 0xa5a55a5au;
		}
		h = fnv_mix(h, u ^ (unsigned int)s);
	}
	return h;
}

static unsigned int test_float_ops(unsigned int h) {
	int i;
	float acc;
	float x;
	float s;
	float c;
	float r;
	float f;
	float ce;

	acc = 1.25f;
	for (i = 1; i <= 32; i++) {
		x = (float)i * 0.125f;
		s = (float)sin((double)x);
		c = (float)cos((double)x);
		r = (float)sqrt((double)(x * x + 1.0f));
		f = (float)floor((double)(r * 100.0f));
		ce = (float)ceil((double)(r * 100.0f));
		acc = acc * 0.75f + (s * c) + (r * 0.25f);
		h = fnv_mix(h, (unsigned int)(int)(acc * 1024.0f));
		h = fnv_mix(h, (unsigned int)(int)f);
		h = fnv_mix(h, (unsigned int)(int)ce);
	}
	return h;
}

static unsigned int test_memory_ops(unsigned int h) {
	unsigned char bytes[64];
	signed char sbytes[16];
	short shorts[16];
	int words_a[VMTEST_MEM_WORDS];
	int words_b[VMTEST_MEM_WORDS];
	float floats[16];
	int i;

	memset(bytes, 0x5a, sizeof(bytes));
	for (i = 0; i < 64; i++) {
		bytes[i] = (unsigned char)((bytes[i] + i * 7) & 0xff);
	}
	for (i = 0; i < 16; i++) {
		sbytes[i] = (signed char)(i * 19 - 120);
		shorts[i] = (short)(i * 1021 - 8000);
		floats[i] = (float)i * 1.5f - 7.25f;
	}
	for (i = 0; i < VMTEST_MEM_WORDS; i++) {
		words_a[i] = (i * 2654435761u) ^ 0x13579bdfu;
	}
	memcpy(words_b, words_a, sizeof(words_b));

	for (i = 0; i < 64; i++) {
		h = fnv_mix(h, (unsigned int)bytes[i]);
	}
	for (i = 0; i < 16; i++) {
		h = fnv_mix(h, (unsigned int)(int)sbytes[i]);
		h = fnv_mix(h, (unsigned int)(int)shorts[i]);
		h = fnv_mix(h, (unsigned int)((int)shorts[i] & 0xffff));
		h = fnv_mix(h, (unsigned int)(int)(floats[i] * 16.0f));
	}
	for (i = 0; i < VMTEST_MEM_WORDS; i++) {
		h = fnv_mix(h, (unsigned int)words_b[i]);
	}
	return h;
}

static int recurse_mix(int depth, int acc) {
	if (depth <= 1) {
		return acc + depth * 3 + 1;
	}
	return recurse_mix(depth - 1, acc ^ (depth * 7)) + recurse_mix(depth - 2, acc + depth);
}

static unsigned int test_jump_table(unsigned int h, int iterations) {
	int i;
	int v;

	v = 11;
	for (i = 0; i < iterations; i++) {
		switch (i & 15) {
		case 0:  v += 3; break;
		case 1:  v ^= 0x1f; break;
		case 2:  v = (v * 3) + 1; break;
		case 3:  v -= 7; break;
		case 4:  v += (i & 31); break;
		case 5:  v ^= (v >> 2); break;
		case 6:  v += 13; break;
		case 7:  v = (v << 1) ^ 5; break;
		case 8:  v -= 11; break;
		case 9:  v += 29; break;
		case 10: v ^= 0x3c; break;
		case 11: v = (v * 5) - 3; break;
		case 12: v += 41; break;
		case 13: v ^= (i * 3); break;
		case 14: v -= 17; break;
		case 15: v = (v >> 1) + 53; break;
		}
		h = fnv_mix(h, (unsigned int)v);
	}
	return h;
}

static unsigned int test_traps(unsigned int h, int *token_count_out, int *bsp_ok_out) {
	char token[64];
	char basegame[64];
	float pt_air[3];
	float pt_solid[3];
	float pt_fog[3];
	int c_air;
	int c_solid;
	int c_fog;
	int count;
	int i;

	count = 0;
	while (trap_GetEntityToken(token, sizeof(token))) {
		count++;
		h = fnv_mix(h, (unsigned int)(unsigned char)token[0]);
	}
	*token_count_out = count;

	memset(basegame, 0, sizeof(basegame));
	trap_Cvar_VariableStringBuffer("fs_basegame", basegame, sizeof(basegame));
	for (i = 0; i < (int)sizeof(basegame) && basegame[i] != '\0'; i++) {
		h = fnv_mix(h, (unsigned int)(unsigned char)basegame[i]);
	}

	pt_air[0] = -128.0f; pt_air[1] = 0.0f; pt_air[2] = 32.0f;
	pt_solid[0] = 0.0f; pt_solid[1] = 0.0f; pt_solid[2] = -16.0f;
	pt_fog[0] = 160.0f; pt_fog[1] = 0.0f; pt_fog[2] = 24.0f;
	c_air = trap_PointContents(pt_air, -1);
	c_solid = trap_PointContents(pt_solid, -1);
	c_fog = trap_PointContents(pt_fog, -1);
	h = fnv_mix(h, (unsigned int)c_air);
	h = fnv_mix(h, (unsigned int)c_solid);
	h = fnv_mix(h, (unsigned int)c_fog);
	*bsp_ok_out = (c_air == 0 && (c_solid & 1) != 0 && (c_fog & 64) != 0) ? 1 : 0;
	return h;
}

static char *append_str(char *dst, const char *src) {
	while (*src) {
		*dst++ = *src++;
	}
	*dst = '\0';
	return dst;
}

static char *append_hex32(char *dst, unsigned int v) {
	static const char hex[] = "0123456789abcdef";
	int shift;

	*dst++ = '0';
	*dst++ = 'x';
	for (shift = 28; shift >= 0; shift -= 4) {
		*dst++ = hex[(v >> shift) & 0xfu];
	}
	*dst = '\0';
	return dst;
}

static char *append_int(char *dst, int v) {
	char tmp[16];
	unsigned int u;
	int n;

	if (v < 0) {
		*dst++ = '-';
		u = (unsigned int)(-(v + 1)) + 1u;
	} else {
		u = (unsigned int)v;
	}
	n = 0;
	do {
		tmp[n++] = (char)('0' + (u % 10u));
		u /= 10u;
	} while (u != 0u);
	while (n > 0) {
		*dst++ = tmp[--n];
	}
	*dst = '\0';
	return dst;
}

static int vmtest_run_init(void) {
	unsigned int hash;
	int loops;
	int start_ms;
	int elapsed_ms;
	int rec;
	int tokens;
	int bsp_ok;
	int vm_mode;
	char line[256];
	char *p;

	loops = trap_Cvar_VariableIntegerValue("vmtest_loops");
	if (loops <= 0) {
		loops = VMTEST_DEFAULT_LOOPS;
	}
	vm_mode = trap_Cvar_VariableIntegerValue("vm_game");

	start_ms = trap_Milliseconds();
	hash = 2166136261u;
	hash = test_integer_ops(hash);
	hash = test_float_ops(hash);
	hash = test_memory_ops(hash);
	rec = recurse_mix(14, 7);
	hash = fnv_mix(hash, (unsigned int)rec);
	hash = test_jump_table(hash, loops);
	hash = test_traps(hash, &tokens, &bsp_ok);
	elapsed_ms = trap_Milliseconds() - start_ms;

	p = line;
	p = append_str(p, "Q3M_VMTEST_RESULT hash=");
	p = append_hex32(p, hash);
	p = append_str(p, " loops=");
	p = append_int(p, loops);
	p = append_str(p, " elapsed_ms=");
	p = append_int(p, elapsed_ms);
	p = append_str(p, " tokens=");
	p = append_int(p, tokens);
	p = append_str(p, " bsp_ok=");
	p = append_int(p, bsp_ok);
	p = append_str(p, " vm_game=");
	p = append_int(p, vm_mode);
	p = append_str(p, "\n");
	trap_Print(line);
	return 0;
}
