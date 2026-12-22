#include "q1-sp.h"

#include <ctype.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>
#include <zlib.h>

typedef const unsigned char *Bytes;

static uint32_t le16(Bytes b)
{
    return b[0] | (uint32_t)b[1] << 8;
}

uint32_t le32(Bytes b)
{
    return le16(b) | le16(b + 2) << 16;
}

static uint32_t be16(Bytes b)
{
    return (uint32_t)b[0] << 8 | b[1];
}

static uint32_t be32(Bytes b)
{
    return be16(b) << 16 | be16(b + 2);
}

static bool within(uint64_t size, uint64_t at, uint64_t length)
{
    return at <= size && length <= size - at;
}

static uint32_t crc(uint32_t *table, uint32_t polynomial, uint32_t value, Bytes p, uint64_t length)
{
    if (!table[1])
        for (uint32_t i = 0; i < 256; i++) {
            uint32_t entry = i << 24;
            for (int bit = 0; bit < 8; bit++)
                entry = entry << 1 ^ (entry >> 31 ? polynomial : 0);
            table[i] = entry;
        }
    while (length--)
        value = value << 8 ^ table[value >> 24 ^ *p++];
    return value;
}

static uint32_t page_crc(uint32_t value, Bytes p, uint64_t length)
{
    static uint32_t table[256];
    return crc(table, 0x04c11db7, value, p, length);
}

static State check_ogg(Bytes p, uint64_t size, const char *codec)
{
    static const unsigned char blank[4];
    size_t length = strlen(codec);
    if (size < 4 || memcmp(p, "OggS", 4))
        return BAD_HEADER;
    for (uint64_t at = 0, page; at < size; at += page) {
        Bytes head = p + at;
        if (size - at < 27 || size - at < 27u + head[26])
            return TRUNCATED;
        if (memcmp(head, "OggS", 4))
            return DAMAGED;
        page = 27 + head[26];
        for (unsigned i = 0; i < head[26]; i++)
            page += head[27 + i];
        if (page > size - at)
            return TRUNCATED;
        if (!at && (page < 27 + head[26] + length || memcmp(head + 27 + head[26], codec, length)))
            return BAD_HEADER;
        uint32_t value = page_crc(page_crc(page_crc(0, head, 22), blank, 4), head + 26, page - 26);
        if (value != le32(head + 22))
            return DAMAGED;
    }
    return OK;
}

static unsigned flac_header(Bytes p, uint64_t size, uint64_t *samples)
{
    static uint32_t table[256];
    static const uint16_t blocks[16] = {
        0, 192, 576, 1152, 2304, 4608, 0, 0, 256, 512, 1024, 2048, 4096, 8192, 16384, 32768
    };
    if (size < 6 || p[0] != 0xff || (p[1] & 0xfe) != 0xf8 || p[2] < 16 || (p[2] & 15) == 15 || p[3] >> 4 > 10 || p[3] & 1)
        return 0;
    unsigned block = p[2] >> 4, rate = p[2] & 15, length = 5;
    if (p[4] & 0x80)
        for (unsigned bit = 0x40; p[4] & bit; bit >>= 1)
            length++;
    unsigned extra = length;
    length += (block == 6 ? 1 : block == 7 ? 2 : 0) + (rate == 12 ? 1 : rate > 12 ? 2 : 0);
    if (length >= size || crc(table, 0x07000000, 0, p, length) >> 24 != p[length])
        return 0;
    *samples = block == 6 ? p[extra] + 1u : block == 7 ? be16(p + extra) + 1 : blocks[block];
    return length + 1;
}

static State check_flac(Bytes p, uint64_t size)
{
    static uint32_t table[256];
    if (size < 4 || memcmp(p, "fLaC", 4))
        return BAD_HEADER;
    if (size < 42)
        return TRUNCATED;
    if (be32(p + 4) << 1 != 34 << 1)
        return DAMAGED;
    uint64_t total = (uint64_t)(p[21] & 15) << 32 | be32(p + 22), heard = 0, at = 4;
    for (bool last = false; !last; ) {
        if (size - at < 4)
            return TRUNCATED;
        last = p[at] & 0x80;
        at += 4 + (be32(p + at) & 0xffffff);
        if (at > size)
            return TRUNCATED;
    }
    while (at < size) {
        uint64_t samples, next;
        uint64_t end = at + flac_header(p + at, size - at, &samples);
        if (end == at)
            return DAMAGED;
        uint32_t value = crc(table, 0x80050000, 0, p + at, end - at);
        do {
            if (end == size)
                return DAMAGED;
            value = crc(table, 0x80050000, value, p + end++, 1);
        } while (value || (end != size && !flac_header(p + end, size - end, &next)));
        heard += samples;
        at = end;
    }
    return heard && (!total || heard == total) ? OK : TRUNCATED;
}

static uint32_t mpeg_frame(Bytes p)
{
    static const uint8_t bitrates[5][16] = {
        {0, 4, 8, 12, 16, 20, 24, 28, 32, 36, 40, 44, 48, 52, 56},
        {0, 4, 6, 7, 8, 10, 12, 14, 16, 20, 24, 28, 32, 40, 48},
        {0, 4, 5, 6, 7, 8, 10, 12, 14, 16, 20, 24, 28, 32, 40},
        {0, 4, 6, 7, 8, 10, 12, 14, 16, 18, 20, 22, 24, 28, 32},
        {0, 1, 2, 3, 4, 5, 6, 7, 8, 10, 12, 14, 16, 18, 20}
    };
    static const uint16_t rates[3] = {44100, 48000, 32000};
    unsigned version = p[1] >> 3 & 3, layer = 4 - (p[1] >> 1 & 3), rate = p[2] >> 2 & 3, padding = p[2] >> 1 & 1;
    if (p[0] != 0xff || p[1] < 0xe0 || version == 1 || layer == 4 || rate == 3)
        return 0;
    bool first = version == 3;
    uint32_t bits = bitrates[first ? layer - 1 : layer == 1 ? 3 : 4][p[2] >> 4] * 8000u;
    uint32_t hz = rates[rate] >> (first ? 0 : version == 2 ? 1 : 2);
    if (!bits)
        return 0;
    if (layer == 1)
        return (12 * bits / hz + padding) * 4;
    return (first || layer == 2 ? 144 : 72) * bits / hz + padding;
}

static uint64_t ape_tag(Bytes p)
{
    return (uint64_t)le32(p + 12) + (le32(p + 8) == 2000 && p[23] & 0x80 ? 32 : 0);
}

static uint64_t musicmatch_tag(Bytes p, uint64_t size)
{
    static const uint16_t metadata[] = {7868, 7936, 8004, 8132};
    static const char sync[10] = "18273645";
    uint32_t image = le32(p + size - 68), version = le32(p + size - 56);
    for (size_t i = 0; i < sizeof metadata / sizeof *metadata; i++) {
        uint64_t length = metadata[i] + 256 + 20 + 48;
        if (length > size || memcmp(p + size - length, sync, sizeof sync))
            continue;
        length += version > image ? version - image : 0;
        return length + 256 <= size && !memcmp(p + size - length - 256, sync, sizeof sync) ? length + 256 : length;
    }
    return 0;
}

static uint64_t trailing_tag(Bytes p, uint64_t size)
{
    enum { LYRICS = 5109 };
    Bytes end = p + size;
    if (size < 128)
        return 0;
    if (!memcmp(end - 32, "APETAGEX", 8))
        return ape_tag(end - 32);
    if (!memcmp(end - 48, "Brava Software Inc.", 19))
        return musicmatch_tag(p, size);
    if (!memcmp(end - 9, "LYRICS200", 9)) {
        uint64_t length = 0;
        for (int i = 15; i > 9; i--) {
            if (!isdigit(end[-i]))
                return 0;
            length = length * 10 + end[-i] - '0';
        }
        length += 15;
        return length >= 26 && length <= size && !memcmp(end - length, "LYRICSBEGIN", 11) ? length : 0;
    }
    if (!memcmp(end - 9, "LYRICSEND", 9))
        for (uint64_t length = 20; length <= size && length <= LYRICS; length++)
            if (!memcmp(end - length, "LYRICSBEGIN", 11))
                return length;
    return memcmp(end - 128, "TAG", 3) ? 0 : 128;
}

static State check_mpeg(Bytes p, uint64_t size)
{
    uint64_t at = 0;
    unsigned frames = 0;
    if (size >= 10 && !memcmp(p, "ID3", 3)) {
        at = 10 + ((p[6] & 127u) << 21 | (p[7] & 127u) << 14 | (p[8] & 127u) << 7 | (p[9] & 127u)) + (p[5] & 16 ? 10 : 0);
        while (at < size && !p[at])
            at++;
    } else if (size >= 32 && !memcmp(p, "APETAGEX", 8)) {
        at = ape_tag(p);
    }
    for (uint64_t tag; at < size && (tag = trailing_tag(p + at, size - at)); size -= tag)
        if (tag > size - at)
            return TRUNCATED;
    for (; at < size; frames++) {
        uint64_t left = size - at;
        uint32_t frame = left < 4 ? 0 : mpeg_frame(p + at);
        if (!frame)
            return !frames ? BAD_HEADER : left < 4 ? TRUNCATED : DAMAGED;
        if (frame > left)
            return TRUNCATED;
        at += frame;
    }
    return frames ? OK : TRUNCATED;
}

static State check_wav(Bytes p, uint64_t size)
{
    if (size < 12 || memcmp(p, "RIFF", 4) || memcmp(p + 8, "WAVE", 4))
        return BAD_HEADER;
    bool format = false;
    for (uint64_t at = 12; size - at >= 8; ) {
        uint32_t length = le32(p + at + 4);
        Bytes body = p + at + 8;
        if (length > size - at - 8)
            return TRUNCATED;
        if (!memcmp(p + at, "data", 4))
            return format && length ? OK : DAMAGED;
        if (!memcmp(p + at, "fmt ", 4)) {
            if (length < 16 || le16(body) != 1)
                return BAD_HEADER;
            uint32_t channels = le16(body + 2), bits = le16(body + 14);
            if (channels < 1 || channels > 2 || (bits != 8 && bits != 16))
                return BAD_HEADER;
            format = true;
        }
        at += 8 + (uint64_t)length + (length & 1);
        if (at > size)
            break;
    }
    return TRUNCATED;
}

static State check_mod_music(Bytes p, uint64_t size)
{
    if (size < 1084)
        return TRUNCATED;
    Bytes tag = p + 1080;
    uint64_t channels = 0, end = 1084;
    if (!memcmp(tag, "M.K.", 4) || !memcmp(tag, "M!K!", 4) || !memcmp(tag, "FLT4", 4))
        channels = 4;
    else if (!memcmp(tag, "FLT8", 4) || !memcmp(tag, "OCTA", 4) || !memcmp(tag, "CD81", 4))
        channels = 8;
    else if (tag[0] >= '1' && tag[0] <= '9' && !memcmp(tag + 1, "CHN", 3))
        channels = tag[0] - '0';
    else if (tag[0] >= '1' && tag[0] <= '3' && tag[1] >= '0' && tag[1] <= '9' && !memcmp(tag + 2, "CH", 2))
        channels = (tag[0] - '0') * 10 + tag[1] - '0';
    if (!channels)
        return BAD_HEADER;
    unsigned patterns = 0;
    for (int i = 0; i < 128; i++)
        if (p[952 + i] > patterns)
            patterns = p[952 + i];
    end += (patterns + 1) * 256 * channels;
    for (int i = 0; i < 31; i++)
        end += be16(p + 42 + i * 30) * 2;
    return end <= size ? OK : TRUNCATED;
}

static State check_s3m(Bytes p, uint64_t size)
{
    if (size < 96 || memcmp(p + 44, "SCRM", 4))
        return BAD_HEADER;
    uint32_t samples = le16(p + 34), count = samples + le16(p + 36);
    uint64_t table = 96 + le16(p + 32);
    if (!within(size, table, count * 2))
        return TRUNCATED;
    for (uint32_t i = 0; i < count; i++) {
        uint64_t at = le16(p + table + i * 2) * 16;
        if (i >= samples) {
            if (at && (!within(size, at, 2) || !within(size, at, le16(p + at))))
                return TRUNCATED;
            continue;
        }
        if (!within(size, at, 80))
            return TRUNCATED;
        Bytes sample = p + at;
        uint64_t length = (uint64_t)le32(sample + 16) << ((sample[31] >> 1 & 1) + (sample[31] >> 2 & 1));
        if (sample[0] == 1 && !within(size, ((uint64_t)sample[13] << 16 | le16(sample + 14)) * 16, length))
            return TRUNCATED;
    }
    return OK;
}

static State check_xm(Bytes p, uint64_t size)
{
    if (size < 80 || memcmp(p, "Extended Module: ", 17) || p[37] != 0x1a)
        return BAD_HEADER;
    uint32_t patterns = le16(p + 70), instruments = le16(p + 72);
    uint64_t at = 60 + (uint64_t)le32(p + 60);
    while (patterns--) {
        if (!within(size, at, 9))
            return TRUNCATED;
        at += (uint64_t)le32(p + at) + le16(p + at + 7);
    }
    while (instruments--) {
        if (!within(size, at, 29))
            return TRUNCATED;
        uint32_t samples = le16(p + at + 27);
        if (samples && !within(size, at, 33))
            return TRUNCATED;
        uint64_t header = samples ? le32(p + at + 29) : 0, data = 0;
        at += le32(p + at);
        if (samples && (header < 4 || !within(size, at, samples * header)))
            return TRUNCATED;
        for (uint32_t i = 0; i < samples; i++)
            data += le32(p + at + i * header);
        at += samples * header + data;
    }
    return at <= size ? OK : TRUNCATED;
}

static bool it_sample(Bytes p, uint64_t size, Bytes sample, uint64_t *budget)
{
    unsigned flags = sample[18], wide = flags >> 1 & 1, stereo = flags >> 2 & 1;
    uint64_t length = le32(sample + 48), at = le32(sample + 72), block = wide ? 0x4000 : 0x8000;
    if (!(flags & 1))
        return true;
    if (!(flags & 8))
        return within(size, at, length << (wide + stereo));
    for (uint64_t blocks = (length + block - 1) / block << stereo; blocks; blocks--) {
        if (!within(size, at, 2) || !*budget)
            return false;
        at += 2 + le16(p + at);
        --*budget;
    }
    return at <= size;
}

static State check_it(Bytes p, uint64_t size)
{
    if (size < 192 || memcmp(p, "IMPM", 4))
        return BAD_HEADER;
    uint32_t instruments = le16(p + 34), samples = le16(p + 36), patterns = le16(p + 38);
    uint64_t table = 192 + le16(p + 32), budget = size / 2;
    if (!within(size, table, (instruments + samples + patterns) * UINT64_C(4)))
        return TRUNCATED;
    for (uint32_t i = 0; i < instruments + samples + patterns; i++) {
        uint64_t at = le32(p + table + i * UINT64_C(4));
        if (i < instruments) {
            if (!within(size, at, 547))
                return TRUNCATED;
        } else if (i < instruments + samples) {
            if (!within(size, at, 80) || !it_sample(p, size, p + at, &budget))
                return TRUNCATED;
        } else if (at && (!within(size, at, 8) || !within(size, at + 8, le16(p + at)))) {
            return TRUNCATED;
        }
    }
    return OK;
}

static int64_t package_index(Bytes p, uint64_t size, uint64_t *at)
{
    if (*at >= size)
        return -1;
    unsigned byte = p[(*at)++], shift = 6;
    bool negative = byte & 0x80, more = byte & 0x40;
    int64_t value = byte & 0x3f;
    for (; more && shift <= 27; shift += 7) {
        if (*at >= size)
            return -1;
        byte = p[(*at)++];
        value |= (int64_t)(byte & 0x7f) << shift;
        more = byte & 0x80;
    }
    return negative ? -value : value;
}

static State check_umx(Bytes p, uint64_t size)
{
    if (size < 64 || le32(p) != 0x9e2a83c1)
        return BAD_HEADER;
    uint32_t version = le32(p + 4);
    uint64_t at = le32(p + 24);
    package_index(p, size, &at);
    package_index(p, size, &at);
    at += version >= 60 ? 4 : 0;
    package_index(p, size, &at);
    at += 4;
    int64_t length = package_index(p, size, &at), start = package_index(p, size, &at);
    if (length <= 0 || start <= 0)
        return TRUNCATED;
    at = (uint64_t)start + (version < 40 ? 8 : 0) + (version < 60 ? 16 : 0);
    package_index(p, size, &at);
    package_index(p, size, &at);
    at += version > 61 ? 4 : 0;
    length = package_index(p, size, &at);
    if (length <= 0 || !within(size, at, (uint64_t)length))
        return TRUNCATED;
    static State (*const formats[])(Bytes, uint64_t) = {
        check_it, check_s3m, check_xm, check_wav, check_mpeg, check_mod_music
    };
    State state = BAD_HEADER;
    for (size_t i = 0; state == BAD_HEADER && i < sizeof formats / sizeof *formats; i++)
        state = formats[i](p + at, (uint64_t)length);
    return state;
}

bool sniff_music(Kind kind, Bytes head, size_t length)
{
    switch (kind) {
    case OGG:
    case OPUS: return length >= 4 && !memcmp(head, "OggS", 4);
    case MP3: return length >= 4 && (!memcmp(head, "ID3", 3) || (length >= 8 && !memcmp(head, "APETAGEX", 8)) || mpeg_frame(head));
    case FLAC: return length >= 4 && !memcmp(head, "fLaC", 4);
    case WAV: return length >= 12 && !memcmp(head, "RIFF", 4) && !memcmp(head + 8, "WAVE", 4);
    case IT: return length >= 4 && !memcmp(head, "IMPM", 4);
    case S3M: return length >= 48 && !memcmp(head + 44, "SCRM", 4);
    case XM: return length >= 17 && !memcmp(head, "Extended Module: ", 17);
    case UMX: return length >= 4 && le32(head) == 0x9e2a83c1;
    default: return length >= 48;
    }
}

const unsigned char *zip_end(Bytes tail, size_t length)
{
    enum { RECORD = 22 };
    for (size_t at = length < RECORD ? 0 : length - RECORD + 1; at-- > 0; )
        if (!memcmp(tail + at, "PK\5\6", 4) && at + RECORD + le16(tail + at + 20) == length)
            return tail + at;
    return NULL;
}

static bool unpacks(z_stream *stream, Bytes data, Bytes entry)
{
    static unsigned char out[1 << 16];
    uint32_t packed = le32(entry + 20), length = le32(entry + 24), method = le16(entry + 10);
    uLong sum = crc32(0, NULL, 0);
    if (!method)
        return packed == length && crc32(sum, data, packed) == le32(entry + 16);
    if (method != Z_DEFLATED || inflateReset(stream) != Z_OK)
        return false;
    stream->next_in = (Bytef *)(uintptr_t)data;
    stream->avail_in = packed;
    int result;
    do {
        stream->next_out = out;
        stream->avail_out = sizeof out;
        result = inflate(stream, Z_NO_FLUSH);
        sum = crc32(sum, out, sizeof out - stream->avail_out);
    } while (result == Z_OK && stream->total_out <= length);
    return result == Z_STREAM_END && stream->total_out == length && !stream->avail_in && sum == le32(entry + 16);
}

static State check_kpf(Bytes p, uint64_t size)
{
    if (size < 4 || memcmp(p, "PK\3\4", 4))
        return BAD_HEADER;
    size_t tail = size < 22 + UINT16_MAX ? (size_t)size : 22 + UINT16_MAX;
    Bytes record = zip_end(p + size - tail, tail);
    if (!record)
        return TRUNCATED;
    uint64_t start = le32(record + 16), at = start, end = start + le32(record + 12);
    if (end > (uint64_t)(record - p))
        return TRUNCATED;
    z_stream stream = {0};
    if (inflateInit2(&stream, -MAX_WBITS) != Z_OK)
        return UNREADABLE;
    unsigned count = le16(record + 10), good = 0;
    for (; good < count && end - at >= 46 && !memcmp(p + at, "PK\1\2", 4); good++) {
        Bytes entry = p + at;
        uint64_t local = le32(entry + 42), next = at + 46 + le16(entry + 28) + le16(entry + 30) + le16(entry + 32);
        if (next > end || entry[8] & 1 || !within(start, local, 30) || memcmp(p + local, "PK\3\4", 4))
            break;
        uint64_t data = local + 30 + le16(p + local + 26) + le16(p + local + 28);
        if (!within(start, data, le32(entry + 20)) || !unpacks(&stream, p + data, entry))
            break;
        at = next;
    }
    inflateEnd(&stream);
    return count && good == count && at == end ? OK : DAMAGED;
}

static State check_loose(int fd)
{
    static const uint32_t magics[] = {
        0x464c457f, 0xfeedface, 0xfeedfacf, 0xcefaedfe, 0xcffaedfe, 0xcafebabe, 0xbebafeca, 0xcafebabf, 0xbfbafeca
    };
    unsigned char head[64], mark[4];
    ssize_t length = pread(fd, head, sizeof head, 0);
    if (length < 0)
        return UNREADABLE;
    for (size_t i = 0; length >= 4 && i < sizeof magics / sizeof *magics; i++)
        if (le32(head) == magics[i])
            return UNSAFE;
    if (length < 64 || memcmp(head, "MZ", 2) || pread(fd, mark, 4, le32(head + 60)) != 4)
        return OK;
    return memcmp(mark, "PE\0\0", 4) ? OK : UNSAFE;
}

State check_content(Kind kind, int fd, uint64_t size)
{
    unsigned marks = 0;
    if (kind == PAK)
        return read_pak(fd, size, &marks);
    if (kind == LOOSE)
        return check_loose(fd);
    if (kind == TEXT || !size)
        return kind == TEXT ? OK : TRUNCATED;
    Bytes p = mmap(NULL, size, PROT_READ, MAP_PRIVATE, fd, 0);
    if (p == MAP_FAILED)
        return UNREADABLE;
    State state = UNREADABLE;
    switch (kind) {
    case KPF: state = check_kpf(p, size); break;
    case OGG: state = check_ogg(p, size, "\1vorbis"); break;
    case OPUS: state = check_ogg(p, size, "OpusHead"); break;
    case MP3: state = check_mpeg(p, size); break;
    case FLAC: state = check_flac(p, size); break;
    case WAV: state = check_wav(p, size); break;
    case IT: state = check_it(p, size); break;
    case S3M: state = check_s3m(p, size); break;
    case XM: state = check_xm(p, size); break;
    case MOD: state = check_mod_music(p, size); break;
    default: state = check_umx(p, size); break;
    }
    munmap((void *)(uintptr_t)p, size);
    return state;
}
