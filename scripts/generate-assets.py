#!/usr/bin/env python3
"""Generate HonkSpine's bundled artwork, effects and Mandarin voice lines offline."""
import argparse
import math
from pathlib import Path
import struct
import subprocess
import sys
import wave
import zlib

SIZE = 256
AA = 3
INK = (55, 59, 62, 255)
PAPER = (255, 250, 231, 255)
GOLD = (250, 163, 60, 255)


class Sprite:
    """Supersampled vector fills on transparent RGBA."""
    def __init__(self):
        self.width = SIZE * AA
        self.pixels = bytearray(self.width ** 2 * 4)

    def polygon(self, points, color):
        edges = list(zip(points, points[1:] + points[:1]))
        for row in range(max(0, int(min(y for _, y in points) * AA)),
                         min(self.width, math.ceil(max(y for _, y in points) * AA))):
            y = (row + 0.5) / AA
            cuts = sorted(x1 + (y - y1) * (x2 - x1) / (y2 - y1)
                          for (x1, y1), (x2, y2) in edges if min(y1, y2) <= y < max(y1, y2))
            for a, b in zip(cuts[::2], cuts[1::2]):
                left = max(0, math.ceil(a * AA - 0.5))
                right = min(self.width, math.ceil(b * AA - 0.5))
                start = (self.width * row + left) * 4
                self.pixels[start:start + (right - left) * 4] = bytes(color) * (right - left)

    def ellipse(self, x, y, rx, ry, color):
        self.polygon([(x + rx * math.cos(i * math.tau / 72), y + ry * math.sin(i * math.tau / 72))
                      for i in range(72)], color)

    def shape(self, start, curves, color):
        points = [start]
        for x1, y1, x2, y2, x3, y3 in curves:
            x0, y0 = points[-1]
            for i in range(1, 21):
                t = i / 20
                u = 1 - t
                points.append((u**3*x0 + 3*u*u*t*x1 + 3*u*t*t*x2 + t**3*x3,
                               u**3*y0 + 3*u*u*t*y1 + 3*u*t*t*y2 + t**3*y3))
        self.polygon(points, color)

    def save(self, path):
        rows = bytearray()
        for y in range(SIZE):
            rows.append(0)
            for x in range(SIZE):
                sums = [0, 0, 0, 0]
                for dy in range(AA):
                    pos = ((y*AA + dy) * self.width + x*AA) * 4
                    for dx in range(AA):
                        r, g, b, a = self.pixels[pos:pos+4]
                        for i, val in enumerate((r*a, g*a, b*a, a)):
                            sums[i] += val
                        pos += 4
                alpha = sums[3]
                rows.extend([v // max(1, alpha) for v in sums[:3]] + [alpha // AA**2])
        def chunk(tag, payload):
            data = tag + payload
            return struct.pack('!I', len(payload)) + data + struct.pack('!I', zlib.crc32(data))
        header = struct.pack('!2I5B', SIZE, SIZE, 8, 6, 0, 0, 0)
        path.write_bytes(bytes.fromhex('89504e470d0a1a0a') + chunk(b'IHDR', header) +
                         chunk(b'IDAT', zlib.compress(rows, 9)) + chunk(b'IEND', b''))


def goose(path, mood):
    s = Sprite()
    dy = {'good': 0, 'warn': 5, 'crit': 12}[mood]
    s.ellipse(129, 223, 76, 8, (46, 50, 46, 42))
    for x in (87, 139):
        s.polygon([(x,195),(x+9,194),(x+8,212),(x+27,218),(x+24,222),(x-3,220)], INK)
        s.polygon([(x+3,196),(x+6,196),(x+5,214),(x+22,219),(x+1,217)], GOLD)
    # Tail, belly and the S curve of the neck share one silhouette.
    s.shape((20,125), [(28,140,58,148,76,140),(97,133,133,155,140,120),
                        (146,96,121,66,145,42+dy),(169,19+dy,201,32+dy,205,55+dy),
                        (213,78+dy,182,85+dy,178,103+dy),(166,131,201,159,170,188),
                        (141,216,87,211,58,191),(38,179,24,155,20,125)], INK)
    s.shape((26,137), [(43,152,61,151,78,145),(106,138,135,156,144,122),
                        (151,93,128,64,149,46+dy),(170,26+dy,197,37+dy,201,57+dy),
                        (208,76+dy,177,83+dy,173,103+dy),(161,134,194,160,166,185),
                        (133,214,83,202,60,186),(43,173,32,151,26,137)], PAPER)
    s.shape((48,153), [(83,164,102,134,133,149),(150,167,121,191,97,186),
                        (70,184,61,171,48,153)], (197, 201, 181,255))
    s.shape((55,155), [(86,166,108,141,132,152),(136,166,119,180,103,181),
                        (83,181,67,168,55,155)], (239,234,211,255))
    # Mallard-green inspector's neckerchief with a gold pin.
    s.polygon([(141,104+dy),(173,108+dy),(174,118+dy),(157,115+dy),(144,132+dy),(141,114+dy)], (48,100,89,255))
    s.ellipse(162,113+dy,3,3,GOLD)
    s.shape((198,60+dy), [(211,58+dy,223,66+dy,237,66+dy),(235,78+dy,210,84+dy,194,74+dy),
                            (195,71+dy,198,67+dy,198,60+dy)], INK)
    s.shape((201,64+dy), [(216,62+dy,221,69+dy,232,69+dy),(226,76+dy,209,78+dy,198,72+dy),
                            (200,69+dy,201,67+dy,201,64+dy)], GOLD)
    cheek = {'good': (248,205,176,255), 'warn': (246,158,131,255), 'crit': (235,105,94,255)}[mood]
    s.ellipse(169,72+dy,12 if dy else 7,6,cheek)
    s.ellipse(186,56+dy,4,5,INK)
    s.ellipse(187,54+dy,1.3,1.3,PAPER)
    if dy:
        s.polygon([(176,45+dy),(191,51+dy),(192,55+dy),(175,50+dy)],INK)
    if mood == 'crit':
        for x,y in [(210,34),(224,41)]:
            s.polygon([(x,y),(x+6,y-10),(x+9,y-7),(x+3,y+2)],cheek)
    s.save(path)


def effect(path, notes, honk=False):
    rate = 44100
    samples = bytearray()
    for hz, duration in notes:
        for i in range(int(rate * duration)):
            t = i / rate
            envelope = min(1, t / 0.008) * min(1, (duration-t) / 0.026) * math.exp(-2.5*t/duration)
            phase = math.tau * hz * (t + (0.18*t*t/duration if honk else 0))
            value = math.sin(phase) + (0.42 if honk else 0.19)*math.sin(2*phase) + 0.13*math.sin(3*phase)
            samples.extend(struct.pack('<h', int(13000*value*envelope)))
    with wave.open(str(path), 'wb') as sound:
        sound.setparams((1, 2, rate, 0, 'NONE', 'not compressed'))
        sound.writeframes(samples)


LINES = {'crit': ['脖子收一收，屏幕不会跑。', '这位同学，你的腰下班了吗？', '抬起头来，让大鹅看看你的气势。',
                  '再往前一点，就要钻进屏幕啦。', '坐直一点，大鹅正在巡逻。'],
         'praise': ['漂亮，这个坐姿我给满分。', '稳住了，保住连击！']}


def make_voice(root, temporary):
    for kind, lines in LINES.items():
        (root / kind).mkdir(exist_ok=True)
        for line in lines:
            wav = temporary / 'tingting.wav'
            subprocess.run(['say', '-v', 'Tingting', '--file-format=WAVE', '--data-format=LEI16@22050',
                            '-o', str(wav), line], check=True)
            with wave.open(str(wav)) as sound:
                if sound.getnframes() < sound.getframerate() // 5:
                    raise ValueError('Tingting 未生成有效语音，请检查系统中文语音及语音服务访问权限。')
            target = root / kind / (line + '.m4a')
            subprocess.run(['afconvert', '-f', 'm4af', '-d', 'aac', str(wav), str(target)], check=True)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('resources', type=Path)
    parser.add_argument('temporary', type=Path)
    args = parser.parse_args()
    root = args.resources
    root.mkdir(parents=True, exist_ok=True)
    args.temporary.mkdir(parents=True, exist_ok=True)
    for mood in ('good', 'warn', 'crit'):
        goose(root / ('goose_' + mood + '.png'), mood)
    (root / 'sfx').mkdir(exist_ok=True)
    effect(root / 'sfx/honk.wav', [(310, 0.13), (370, 0.18)], True)
    effect(root / 'sfx/parry.wav', [(880, 0.09), (1320, 0.23)])
    effect(root / 'sfx/levelup.wav', [(660, 0.10), (825, 0.10), (990, 0.10), (1320, 0.32)])
    try:
        make_voice(root, args.temporary)
    except (OSError, ValueError, wave.Error, subprocess.CalledProcessError) as error:
        print(str(error), file=sys.stderr)
        return 2
    print('资源已生成：3 张 PNG、3 个 WAV、7 条中文 M4A。')
    return 0


if __name__ == '__main__':
    sys.exit(main())
