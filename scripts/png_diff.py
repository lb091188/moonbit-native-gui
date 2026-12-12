#!/usr/bin/env python3
"""零依赖 PNG 像素比对：给视觉回归用（mac / linux / win 三平台只要 python3）。

用法：
  python3 png_diff.py <基线.png> <实际.png> [--tol N] [--max-ratio P]
  python3 png_diff.py <基线.png> <实际.png> --diff-out /tmp/diff.png

判据：
  - 逐像素比，单通道差 > tol 记为「差异像素」
  - 差异比例 <= max-ratio 视为通过（默认 0.2%，容忍抗锯齿/字体栅格抖动）
  - --diff-out 输出放大后的差异图（差异像素标红），便于人看

退出码：0 通过 / 1 超阈值 / 2 输入或格式错误。
只支持 8 位、非隔行的 RGB(2)/RGBA(6) PNG——本库 png_write_bitmap 产出的就是这两种。
"""
import sys
import zlib
import struct


def read_png(path):
    with open(path, "rb") as f:
        data = f.read()
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError("not a PNG: " + path)
    pos = 8
    width = height = bitdepth = colortype = None
    interlace = 0
    idat = []
    while pos < len(data):
        (length,) = struct.unpack(">I", data[pos:pos + 4])
        ctype = data[pos + 4:pos + 8]
        body = data[pos + 8:pos + 8 + length]
        pos += 12 + length
        if ctype == b"IHDR":
            width, height, bitdepth, colortype, comp, filt, interlace = struct.unpack(">IIBBBBB", body)
        elif ctype == b"IDAT":
            idat.append(body)
        elif ctype == b"IEND":
            break
    if bitdepth != 8 or interlace != 0 or colortype not in (2, 6):
        raise ValueError("unsupported PNG (depth=%s color=%s interlace=%s)" % (bitdepth, colortype, interlace))
    channels = 4 if colortype == 6 else 3
    raw = zlib.decompress(b"".join(idat))
    stride = width * channels
    out = bytearray(width * height * 4)
    prev = bytearray(stride)
    lines = []
    p = 0
    for _ in range(height):
        ft = raw[p]
        p += 1
        line = bytearray(raw[p:p + stride])
        p += stride
        if ft == 1:
            for i in range(channels, stride):
                line[i] = (line[i] + line[i - channels]) & 0xFF
        elif ft == 2:
            for i in range(stride):
                line[i] = (line[i] + prev[i]) & 0xFF
        elif ft == 3:
            for i in range(stride):
                left = line[i - channels] if i >= channels else 0
                line[i] = (line[i] + ((left + prev[i]) >> 1)) & 0xFF
        elif ft == 4:
            for i in range(stride):
                a = line[i - channels] if i >= channels else 0
                b = prev[i]
                c = prev[i - channels] if i >= channels else 0
                pa, pb, pc = abs(b - c), abs(a - c), abs(a + b - 2 * c)
                pr = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
                line[i] = (line[i] + pr) & 0xFF
        prev = line
        lines.append(bytes(line))
    for y in range(height):
        line = lines[y]
        base = y * width * 4
        if channels == 4:
            out[base:base + width * 4] = line
        else:
            for x in range(width):
                out[base + x * 4:base + x * 4 + 3] = line[x * 3:x * 3 + 3]
                out[base + x * 4 + 3] = 255
    return width, height, out


def write_png(path, width, height, rgba):
    raw = bytearray()
    stride = width * 4
    for y in range(height):
        raw.append(0)
        raw += rgba[y * stride:(y + 1) * stride]
    def chunk(tag, body):
        return struct.pack(">I", len(body)) + tag + body + struct.pack(">I", zlib.crc32(tag + body) & 0xFFFFFFFF)
    ihdr = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) +
                chunk(b"IDAT", zlib.compress(bytes(raw), 6)) + chunk(b"IEND", b""))


def sanity(path, min_ink=0.005, min_colors=16):
    """帧健康自检：空白/纯色帧不该当基线，也不该与基线「一致」。

    判据两条：与白底差异超过阈值的像素占比（界面一定有文字/边框/色块），
    以及采样到的不同颜色数（文字抗锯齿会带来多档灰）。两者都过低即判
    「这帧没画出东西」，避免把启动瞬间的空帧写进基线、之后永远 PASS。
    """
    try:
        w, h, px = read_png(path)
    except Exception as e:
        print("SANITY ERR " + str(e))
        return 2
    total = w * h
    ink = 0
    colors = set()
    step = max(1, total // 20000)
    for i in range(0, total, step):
        o = i * 4
        r, g, b = px[o], px[o + 1], px[o + 2]
        if r < 247 or g < 247 or b < 247:
            ink += 1
        colors.add((r >> 3, g >> 3, b >> 3))
    ratio = ink / max(1, (total + step - 1) // step)
    print("SANITY ink=%.3f%% colors=%d" % (ratio * 100, len(colors)))
    ok = ratio >= min_ink and len(colors) >= min_colors
    print("SANITY-RESULT " + ("PASS" if ok else "FAIL 疑似空白帧"))
    return 0 if ok else 1


def main(argv):
    if len(argv) >= 2 and argv[1] == "--sanity":
        return sanity(argv[2]) if len(argv) > 2 else 2
    if len(argv) < 3:
        print(__doc__)
        return 2
    a, b = argv[1], argv[2]
    tol = 8
    max_ratio = 0.002
    diff_out = None
    i = 3
    while i < len(argv):
        if argv[i] == "--tol":
            tol = int(argv[i + 1]); i += 2
        elif argv[i] == "--max-ratio":
            max_ratio = float(argv[i + 1]); i += 2
        elif argv[i] == "--diff-out":
            diff_out = argv[i + 1]; i += 2
        else:
            print("unknown arg: " + argv[i]); return 2
    try:
        w1, h1, p1 = read_png(a)
        w2, h2, p2 = read_png(b)
    except Exception as e:
        print("ERR " + str(e))
        return 2
    if (w1, h1) != (w2, h2):
        print("SIZE %dx%d vs %dx%d" % (w1, h1, w2, h2))
        return 1
    total = w1 * h1
    diff = 0
    worst = 0
    mask = bytearray(total * 4) if diff_out else None
    for i in range(total):
        o = i * 4
        d = max(abs(p1[o] - p2[o]), abs(p1[o + 1] - p2[o + 1]),
                abs(p1[o + 2] - p2[o + 2]), abs(p1[o + 3] - p2[o + 3]))
        if d > worst:
            worst = d
        if d > tol:
            diff += 1
            if mask is not None:
                mask[o] = 255; mask[o + 1] = 0; mask[o + 2] = 0; mask[o + 3] = 255
        elif mask is not None:
            g = (p1[o] * 30 + p1[o + 1] * 59 + p1[o + 2] * 11) // 100
            v = 255 - (g // 3)
            mask[o] = v; mask[o + 1] = v; mask[o + 2] = v; mask[o + 3] = 255
    ratio = diff / total
    print("DIFF pixels=%d/%d ratio=%.4f%% worst=%d tol=%d" % (diff, total, ratio * 100, worst, tol))
    if diff_out and mask is not None:
        write_png(diff_out, w1, h1, mask)
        print("DIFF-IMG " + diff_out)
    ok = ratio <= max_ratio
    print("RESULT " + ("PASS" if ok else "FAIL"))
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
