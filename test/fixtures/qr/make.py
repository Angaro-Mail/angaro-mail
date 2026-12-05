# Erzeugt Test-PDFs mit QR-Codes in verschiedenen Bildformaten (für web/test/pdf-scan.test.ts und test/qr_scan_test.dart)
# Aufruf: python3 make.py   (braucht segno und Pillow)
import segno, zlib, io
from PIL import Image

URL = 'https://quish.example.org/login'
URL2 = 'https://zweiter.example.com/x'

def qr(text, scale=1, border=4):
    q = segno.make(text, error='m')
    buf = io.BytesIO(); q.save(buf, kind='png', scale=scale, border=border); buf.seek(0)
    return Image.open(buf).convert('L')

def pdf(objs, trailer=b''):
    """objs: list of (dict_bytes, stream_bytes|None); Objekte 1..n"""
    out = [b'%PDF-1.7\n']
    for i, (d, s) in enumerate(objs, 1):
        if s is None:
            out.append(f'{i} 0 obj\n'.encode() + d + b'\nendobj\n')
        else:
            out.append(f'{i} 0 obj\n'.encode() + d.replace(b'LEN', str(len(s)).encode()) + b'\nstream\n' + s + b'\nendstream\nendobj\n')
    out.append(b'trailer << /Root 1 0 R >>\n%%EOF\n' + trailer)
    return b''.join(out)

def png_predict(raw, row):
    # PNG-Filter „Up“ (2) bzw. „Sub“ (1) abwechselnd – prüft den Prädiktor
    out = bytearray(); prev = bytes(row)
    for y in range(len(raw) // row):
        line = raw[y*row:(y+1)*row]
        if y % 2:
            out.append(2); out += bytes((line[i] - prev[i]) & 255 for i in range(row))
        else:
            out.append(1); out += bytes((line[i] - (line[i-3] if i >= 3 else 0)) & 255 for i in range(row))
        prev = line
    return bytes(out)

def bits1(im):
    w, h = im.size; row = (w + 7) // 8; out = bytearray()
    px = im.load()
    for y in range(h):
        b = bytearray(row)
        for x in range(w):
            if px[x, y] > 127: b[x >> 3] |= 0x80 >> (x & 7)
        out += b
    return bytes(out)

g = qr(URL, scale=3); w, h = g.size
files = {}
# 8 Bit Grau
files['gray8.pdf'] = pdf([(f'<< /Type /XObject /Subtype /Image /Width {w} /Height {h} /ColorSpace /DeviceGray /BitsPerComponent 8 /Filter /FlateDecode /Length LEN >>'.encode(), zlib.compress(g.tobytes()))])
# 1 Bit, 1 Punkt je Modul
g1 = qr(URL, scale=1); w1, h1 = g1.size
files['gray1.pdf'] = pdf([(f'<< /Subtype /Image /Width {w1} /Height {h1} /ColorSpace /DeviceGray /BitsPerComponent 1 /Filter /FlateDecode /Length LEN >>'.encode(), zlib.compress(bits1(g1)))])
# RGB mit PNG-Prädiktor
rgb = g.convert('RGB').tobytes()
files['rgb-predictor.pdf'] = pdf([(f'<< /Subtype /Image /Width {w} /Height {h} /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /FlateDecode /DecodeParms << /Predictor 15 /Colors 3 /Columns {w} /BitsPerComponent 8 >> /Length LEN >>'.encode(), zlib.compress(png_predict(rgb, w*3)))])
# Farbprofil (ICCBased, N 3) über Verweis
files['icc.pdf'] = pdf([(f'<< /Subtype /Image /Width {w} /Height {h} /ColorSpace [/ICCBased 2 0 R] /BitsPerComponent 8 /Filter /FlateDecode /Length LEN >>'.encode(), zlib.compress(rgb)),
                        (b'<< /N 3 /Length LEN >>', b'ICCPROFILE')])
# Palette (Indexed) mit Farbraum als Verweis in einem Objekt-Stream, Palette als Hex
cs_obj = b'[/Indexed /DeviceRGB 1 <1a2b3cf0f0e8>]'
objstm_head = b'3 0 '
objstm = objstm_head + cs_obj
idx = bytes(0 if v < 128 else 1 for v in g.tobytes())
files['indexed-objstm.pdf'] = pdf([(f'<< /Subtype /Image /Width {w} /Height {h} /ColorSpace 3 0 R /BitsPerComponent 8 /Filter /FlateDecode /Length LEN >>'.encode(), zlib.compress(idx)),
                                   (f'<< /Type /ObjStm /N 1 /First {len(objstm_head)} /Filter /FlateDecode /Length LEN >>'.encode(), zlib.compress(objstm))])
# CMYK
cmyk = bytes(b for v in g.tobytes() for b in (0, 0, 0, 255 - v))
files['cmyk.pdf'] = pdf([(f'<< /Subtype /Image /Width {w} /Height {h} /ColorSpace /DeviceCMYK /BitsPerComponent 8 /Filter /FlateDecode /Length LEN >>'.encode(), zlib.compress(cmyk))])
# Bildmaske (1 Bit, kein Farbraum)
files['mask.pdf'] = pdf([(f'<< /Subtype /Image /Width {w1} /Height {h1} /ImageMask true /Decode [1 0] /Filter /FlateDecode /Length LEN >>'.encode(), zlib.compress(bits1(g1)))])
# Zwei QR-Codes in einem Bild
a = qr(URL, scale=4); b = qr(URL2, scale=4)
both = Image.new('L', (a.width + b.width + 40, max(a.height, b.height)), 255); both.paste(a, (0, 0)); both.paste(b, (a.width + 40, 0))
both.save('two.png')
files['two.pdf'] = pdf([(f'<< /Subtype /Image /Width {both.width} /Height {both.height} /ColorSpace /DeviceGray /BitsPerComponent 8 /Filter /FlateDecode /Length LEN >>'.encode(), zlib.compress(both.tobytes()))])
for n, d in files.items(): open(n, 'wb').write(d)
print(len(files), 'Dateien')
