"""Decode an Apple CgBI (crushed) PNG into a standard PNG so it can be viewed."""
import struct, sys, zlib

def decode(src, dst):
    data = open(src, 'rb').read()
    assert data[:8] == b'\x89PNG\r\n\x1a\n'
    pos = 8
    idat = b''
    out = []
    w = h = bitdepth = colortype = None
    while pos < len(data):
        ln = struct.unpack('>I', data[pos:pos + 4])[0]
        typ = data[pos + 4:pos + 8]
        body = data[pos + 8:pos + 8 + ln]
        pos += 12 + ln
        if typ == b'IHDR':
            w, h, bitdepth, colortype = struct.unpack('>IIBB', body[:10])
            out.append((b'IHDR', body))
        elif typ == b'IDAT':
            idat += body
        elif typ == b'IEND':
            break
        elif typ == b'CgBI':
            continue
        else:
            out.append((typ, body))
    raw = zlib.decompress(idat, -15)
    bpp = 4
    stride = w * bpp
    # unfilter
    recon = bytearray()
    prev = bytearray(stride)
    p = 0
    for _ in range(h):
        f = raw[p]; p += 1
        line = bytearray(raw[p:p + stride]); p += stride
        if f == 1:
            for i in range(bpp, stride):
                line[i] = (line[i] + line[i - bpp]) & 0xFF
        elif f == 2:
            for i in range(stride):
                line[i] = (line[i] + prev[i]) & 0xFF
        elif f == 3:
            for i in range(stride):
                a = line[i - bpp] if i >= bpp else 0
                line[i] = (line[i] + ((a + prev[i]) >> 1)) & 0xFF
        elif f == 4:
            for i in range(stride):
                a = line[i - bpp] if i >= bpp else 0
                b = prev[i]
                c = prev[i - bpp] if i >= bpp else 0
                pa, pb, pc = abs(b - c), abs(a - c), abs(a + b - 2 * c)
                pr = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
                line[i] = (line[i] + pr) & 0xFF
        prev = line
        # BGRA -> RGBA, undo premultiply
        row = bytearray(stride)
        for i in range(0, stride, 4):
            bb, gg, rr, aa = line[i], line[i + 1], line[i + 2], line[i + 3]
            if aa and aa != 255:
                rr = min(255, rr * 255 // aa)
                gg = min(255, gg * 255 // aa)
                bb = min(255, bb * 255 // aa)
            row[i] = rr; row[i + 1] = gg; row[i + 2] = bb; row[i + 3] = aa
        recon += b'\x00' + bytes(row)
    comp = zlib.compress(bytes(recon), 9)
    chunks = [(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 6, 0, 0, 0))]
    for t, b in out:
        if t not in (b'IHDR',):
            chunks.append((t, b))
    chunks.append((b'IDAT', comp))
    with open(dst, 'wb') as fh:
        fh.write(b'\x89PNG\r\n\x1a\n')
        for t, b in chunks:
            fh.write(struct.pack('>I', len(b)) + t + b)
            fh.write(struct.pack('>I', zlib.crc32(t + b) & 0xFFFFFFFF))
        fh.write(struct.pack('>I', 0) + b'IEND' + struct.pack('>I', zlib.crc32(b'IEND') & 0xFFFFFFFF))
    print('wrote', dst, w, h)

decode(sys.argv[1], sys.argv[2])
